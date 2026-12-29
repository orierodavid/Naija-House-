import type { ReactNode } from "react";
import "./globals.css";
export const metadata={title:"Gist House",description:"Gist House reality show"};
export default function RootLayout({children}:{children:ReactNode}){return <html lang="en"><body>{children}</body></html>}
