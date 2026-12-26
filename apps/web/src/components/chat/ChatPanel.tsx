"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import type { FormEvent } from "react";
import { createClient } from "../../lib/supabase/client";

type Message = {
  id: string;
  sender_user_id: string | null;
  message_kind: "user" | "system";
  body: string;
  created_at: string;
};

export function ChatPanel({ audience = "viewer", privateThreadId = null }: { audience?: "viewer" | "housemate"; privateThreadId?: string | null }) {
  const supabase = useMemo(() => createClient(), []);
  const [messages, setMessages] = useState<Message[]>([]);
  const [threadId, setThreadId] = useState<string | null>(null);
  const [userId, setUserId] = useState<string | null>(null);
  const [body, setBody] = useState("");
  const [loading, setLoading] = useState(true);
  const [sending, setSending] = useState(false);
  const [notice, setNotice] = useState("");
  const [weeklySummary, setWeeklySummary] = useState<{ week_number: number; summary: string } | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setNotice("");
    setWeeklySummary(null);
    const { data: auth, error: authError } = await supabase.auth.getUser();
    if (authError || !auth.user) {
      setUserId(null);
      setThreadId(null);
      setMessages([]);
      setNotice("Sign in with a viewer account to join the conversation.");
      setLoading(false);
      return;
    }
    const expectedRole = audience === "viewer" ? "viewer" : "housemate";
    if (auth.user.app_metadata?.role !== expectedRole) {
      setUserId(auth.user.id);
      setThreadId(null);
      setMessages([]);
      setNotice("This conversation is for signed-in " + expectedRole + " accounts.");
      setLoading(false);
      return;
    }
    setUserId(auth.user.id);
    if (privateThreadId) {
      const { data: privateThread, error: privateError } = await supabase.from("chat_threads")
        .select("id").eq("id", privateThreadId).eq("thread_type", "private").maybeSingle();
      if (privateError || !privateThread) {
        setThreadId(null); setMessages([]); setNotice(privateError?.message || "You are not a member of this private conversation."); setLoading(false); return;
      }
      setThreadId(privateThread.id);
      const { data: privateSummary } = await supabase.from("chat_weekly_summaries").select("week_number,summary").eq("thread_id", privateThread.id).order("week_number", { ascending: false }).limit(1).maybeSingle();
      setWeeklySummary(privateSummary || null);
      const { data: privateRows, error: privateRowsError } = await supabase.from("chat_messages")
        .select("id,sender_user_id,message_kind,body,created_at").eq("thread_id", privateThread.id)
        .order("created_at", { ascending: false }).limit(60);
      if (privateRowsError) setNotice(privateRowsError.message);
      setMessages(((privateRows || []) as Message[]).reverse()); setLoading(false); return;
    }
    const { data: season, error: seasonError } = await supabase
      .from("seasons").select("id").in("phase", ["live", "finale"])
      .order("created_at", { ascending: false }).limit(1).maybeSingle();
    if (seasonError || !season) {
      setNotice(seasonError?.message || "There is no live season at the moment.");
      setLoading(false);
      return;
    }
    const { data: thread, error: threadError } = await supabase
      .from("chat_threads").select("id").eq("season_id", season.id)
      .eq("thread_type", audience === "viewer" ? "viewer" : "main_house").maybeSingle();
    if (threadError || !thread) {
      setNotice(threadError?.message || "The chat thread is not available yet.");
      setLoading(false);
      return;
    }
    setThreadId(thread.id);
    const { data: summary } = await supabase.from("chat_weekly_summaries").select("week_number,summary").eq("thread_id", thread.id).order("week_number", { ascending: false }).limit(1).maybeSingle();
    setWeeklySummary(summary || null);
    const { data: rows, error: messageError } = await supabase
      .from("chat_messages").select("id,sender_user_id,message_kind,body,created_at")
      .eq("thread_id", thread.id).order("created_at", { ascending: false }).limit(60);
    if (messageError) setNotice(messageError.message);
    setMessages(((rows || []) as Message[]).reverse());
    setLoading(false);
  }, [audience, privateThreadId, supabase]);

  useEffect(() => { void load(); }, [load]);

  useEffect(() => {
    if (!threadId) return;
    const channel = supabase.channel("stage07-chat-" + threadId)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "chat_messages", filter: "thread_id=eq." + threadId }, (payload: { new: Message }) => {
        const incoming = payload.new as Message;
        setMessages((current) => current.some((item) => item.id === incoming.id) ? current : [...current, incoming].slice(-60));
      })
      .subscribe((status) => {
        // Re-fetch persisted history after every successful subscription/reconnect
        // so messages sent while the client was offline are not lost.
        if (status === "SUBSCRIBED") {
          void supabase.from("chat_messages")
            .select("id,sender_user_id,message_kind,body,created_at")
            .eq("thread_id", threadId)
            .order("created_at", { ascending: false })
            .limit(60)
            .then(({ data }) => {
              const recovered = ((data || []) as Message[]).reverse();
              setMessages((current) => {
                const byId = new Map(current.map((message) => [message.id, message]));
                for (const message of recovered) byId.set(message.id, message);
                return Array.from(byId.values()).sort((a, b) => a.created_at.localeCompare(b.created_at)).slice(-60);
              });
            });
        }
      });
    return () => { void supabase.removeChannel(channel); };
  }, [supabase, threadId]);

  async function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const message = body.trim();
    if (!threadId || !userId || !message || sending) return;
    setSending(true);
    setNotice("");
    const { error } = await supabase.from("chat_messages").insert({
      thread_id: threadId, sender_user_id: userId, message_kind: "user", body: message,
    });
    if (error) setNotice(error.message);
    else setBody("");
    setSending(false);
  }

  return <section className="chat-preview">
    <div className="chat-tabs"><span className="chat-active">☷ {privateThreadId ? "Private chat" : audience === "viewer" ? "Viewer chat" : "Main house chat"}</span></div>
    {weeklySummary && <aside className="chat-weekly-summary"><strong>Week {weeklySummary.week_number} summary</strong><p>{weeklySummary.summary}</p></aside>}
    <div className="chat-empty" aria-live="polite">
      {loading ? <p>Loading conversation…</p> : messages.length === 0 ? <><span className="chat-bubble">☷</span><h2>{threadId ? "Start the conversation" : "Join the conversation"}</h2><p>{notice || "No messages yet. Be the first to say hello."}</p></> : <div className="chat-message-list">
        {messages.map((message) => <article key={message.id} className={message.message_kind === "system" ? "chat-message system" : "chat-message"}>
          <p>{message.body}</p><time>{new Date(message.created_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}</time>
        </article>)}
      </div>}
      {notice && messages.length > 0 && <p role="status">{notice}</p>}
      {!userId && !loading && <a href="/login">Sign in to your account →</a>}
    </div>
    <form className="chat-compose" onSubmit={send}>
      <span aria-hidden="true">☺</span>
      <input aria-label="Chat message" value={body} onChange={(event) => setBody(event.target.value)} placeholder={threadId ? "Type a message…" : "Sign in to chat"} maxLength={1000} disabled={!threadId || sending}/>
      <button type="submit" aria-label="Send message" disabled={!threadId || !body.trim() || sending}>{sending ? "…" : "➤"}</button>
    </form>
  </section>;
}
