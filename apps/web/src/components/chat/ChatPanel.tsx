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
  const [seasonId, setSeasonId] = useState<string | null>(null);
  const [userId, setUserId] = useState<string | null>(null);
  const [body, setBody] = useState("");
  const [loading, setLoading] = useState(true);
  const [sending, setSending] = useState(false);
  const [notice, setNotice] = useState("");
  const [weeklySummary, setWeeklySummary] = useState<{ week_number: number; summary: string } | null>(null);
  const [disclosureNotice, setDisclosureNotice] = useState<{ notice_text: string; acknowledged_at: string | null } | null>(null);

  const load = useCallback(async () => {
    // Clear the previous thread immediately. While a private-thread switch is
    // loading, the composer must not remain enabled against the old thread.
    setLoading(true);
    setThreadId(null);
    setMessages([]);
    setSeasonId(null);
    setNotice("");
    setWeeklySummary(null);
    setDisclosureNotice(null);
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
      const { data: disclosure } = await supabase.from("chat_private_disclosure_notices").select("notice_text,acknowledged_at").eq("thread_id", privateThread.id).eq("participant_user_id", auth.user.id).maybeSingle();
      setDisclosureNotice(disclosure || null);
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
    setSeasonId(season.id);
    setThreadId(thread.id);
    const { data: summary } = await supabase.from("chat_weekly_summaries").select("week_number,summary").eq("thread_id", thread.id).order("week_number", { ascending: false }).limit(1).maybeSingle();
    setWeeklySummary(summary || null);
    const { data: rows, error: messageError } = await supabase
      .from("chat_messages").select("id,sender_user_id,message_kind,body,created_at")
      .eq("thread_id", thread.id).order("created_at", { ascending: false }).limit(60);
    if (messageError) setNotice(messageError.message);
    const history = ((rows || []) as Message[]).reverse();
    if (audience === "viewer") {
      const { data: shared } = await supabase.from("chat_shared_transcripts")
        .select("id,sender_label,body,original_created_at").eq("season_id", season.id)
        .order("original_created_at", { ascending: true }).limit(60);
      const sharedMessages = (shared || []).map((item: { id: string; sender_label: string; body: string; original_created_at: string }) => ({
        id: "shared-" + item.id, sender_user_id: null,
        message_kind: "system" as const, body: "Shared private chat (" + item.sender_label + "): " + item.body,
        created_at: item.original_created_at,
      }));
      setMessages([...history, ...sharedMessages].sort((a, b) => a.created_at.localeCompare(b.created_at)).slice(-60));
    } else setMessages(history);
    setLoading(false);
  }, [audience, privateThreadId, supabase]);

  useEffect(() => { void load(); }, [load]);

  useEffect(() => {
    if (!privateThreadId || audience !== "housemate" || !userId) return;
    const channel = supabase.channel("stage07-disclosure-" + privateThreadId)
      .on("postgres_changes", { event: "*", schema: "public", table: "chat_private_disclosure_notices", filter: "thread_id=eq." + privateThreadId }, () => {
        void supabase.from("chat_private_disclosure_notices")
          .select("notice_text,acknowledged_at").eq("thread_id", privateThreadId).eq("participant_user_id", userId).maybeSingle()
          .then(({ data }: { data: { notice_text: string; acknowledged_at: string | null } | null }) => setDisclosureNotice(data || null));
      })
      .subscribe();
    return () => { void supabase.removeChannel(channel); };
  }, [audience, privateThreadId, supabase, userId]);

  useEffect(() => {
    if (!threadId) return;
    const channel = supabase.channel("stage07-chat-" + threadId)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "chat_messages", filter: "thread_id=eq." + threadId }, (payload: { new: Message }) => {
        const incoming = payload.new as Message;
        setMessages((current) => current.some((item) => item.id === incoming.id) ? current : [...current, incoming].slice(-60));
      });
    if (audience === "viewer" && seasonId) {
      channel.on("postgres_changes", { event: "INSERT", schema: "public", table: "chat_shared_transcripts", filter: "season_id=eq." + seasonId }, (payload: { new: { id: string; sender_label: string; body: string; original_created_at: string } }) => {
        const row = payload.new;
        const incoming: Message = {
          id: "shared-" + row.id, sender_user_id: null, message_kind: "system",
          body: "Shared private chat (" + row.sender_label + "): " + row.body,
          created_at: row.original_created_at,
        };
        setMessages((current) => current.some((item) => item.id === incoming.id) ? current : [...current, incoming].sort((a,b) => a.created_at.localeCompare(b.created_at)).slice(-60));
      });
    }
    channel.subscribe((status: string) => {
        // Re-fetch persisted history after every successful subscription/reconnect
        // so messages sent while the client was offline are not lost.
        if (status === "SUBSCRIBED") {
          void supabase.from("chat_messages")
            .select("id,sender_user_id,message_kind,body,created_at")
            .eq("thread_id", threadId)
            .order("created_at", { ascending: false })
            .limit(60)
            .then(({ data }: { data: Message[] | null }) => {
              const recovered = ((data || []) as Message[]).reverse();
              setMessages((current) => {
                const byId = new Map(current.map((message) => [message.id, message]));
                for (const message of recovered) byId.set(message.id, message);
                return Array.from(byId.values()).sort((a, b) => a.created_at.localeCompare(b.created_at)).slice(-60);
              });
            });
          if (audience === "viewer" && seasonId) {
            void supabase.from("chat_shared_transcripts")
              .select("id,sender_label,body,original_created_at")
              .eq("season_id", seasonId).order("original_created_at", { ascending: true }).limit(60)
              .then(({ data }: { data: { id: string; sender_label: string; body: string; original_created_at: string }[] | null }) => {
                const recovered = (data || []).map((item: { id: string; sender_label: string; body: string; original_created_at: string }): Message => ({
                  id: "shared-" + item.id, sender_user_id: null, message_kind: "system",
                  body: "Shared private chat (" + item.sender_label + "): " + item.body,
                  created_at: item.original_created_at,
                }));
                setMessages((current) => {
                  const byId = new Map(current.map((message) => [message.id, message]));
                  for (const message of recovered) byId.set(message.id, message);
                  return Array.from(byId.values()).sort((a, b) => a.created_at.localeCompare(b.created_at)).slice(-60);
                });
              });
          }
        }
      });
    return () => { void supabase.removeChannel(channel); };
  }, [audience, seasonId, supabase, threadId]);

  async function acknowledgeDisclosure() {
    if (!privateThreadId) return;
    const { error } = await supabase.rpc("stage07_ack_private_chat_disclosure", { p_thread_id: privateThreadId });
    if (error) setNotice(error.message);
    else { setNotice("Disclosure acknowledged. The transcript may be shared only after every participant acknowledges."); await load(); }
  }

  async function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const message = body.trim();
    if (!threadId || !userId || !message || sending) return;
    setSending(true);
    setNotice("");
    const { data: savedMessage, error } = await supabase.from("chat_messages").insert({
      thread_id: threadId, sender_user_id: userId, message_kind: "user", body: message,
    }).select("id,sender_user_id,message_kind,body,created_at").single();
    if (error) setNotice(error.message);
    else {
      setBody("");
      // Use the persisted row returned by PostgREST immediately; Realtime and
      // history recovery remain responsible for other participants/reconnects.
      if (savedMessage) setMessages((current) => current.some((item) => item.id === savedMessage.id)
        ? current : [...current, savedMessage as Message].slice(-60));
    }
    setSending(false);
  }

  return <section className="chat-preview">
    <div className="chat-tabs"><span className="chat-active">☷ {privateThreadId ? "Private chat" : audience === "viewer" ? "Viewer chat" : "Main house chat"}</span></div>
    {weeklySummary && <aside className="chat-weekly-summary"><strong>Week {weeklySummary.week_number} summary</strong><p>{weeklySummary.summary}</p></aside>}
    {privateThreadId && disclosureNotice && <aside className="chat-disclosure-notice">
      <strong>Admin disclosure notice</strong><p>{disclosureNotice.notice_text}</p>
      {disclosureNotice.acknowledged_at ? <small>You've acknowledged this notice.</small> : <button type="button" onClick={() => void acknowledgeDisclosure()}>Acknowledge notice</button>}
    </aside>}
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
