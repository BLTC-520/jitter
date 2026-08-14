import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "@fontsource/ibm-plex-sans/400.css";
import "@fontsource/ibm-plex-sans/500.css";
import "@fontsource/ibm-plex-sans/600.css";
import "@fontsource/ibm-plex-sans-condensed/500.css";
import "@fontsource/ibm-plex-sans-condensed/600.css";
import "@fontsource/ibm-plex-mono/400.css";
import "@fontsource/ibm-plex-mono/500.css";
import "./index.css";
import { App } from "./App";
import { SessionProvider } from "@/state/session";
import type { Fixture } from "@/types";

async function boot() {
  const res = await fetch("/fixtures/sepolia-run.json");
  if (!res.ok) throw new Error("Fixture missing at /fixtures/sepolia-run.json");
  const fixture = (await res.json()) as Fixture;
  const root = document.getElementById("root");
  if (!root) throw new Error("root missing");
  createRoot(root).render(
    <StrictMode>
      <SessionProvider fixture={fixture}>
        <App />
      </SessionProvider>
    </StrictMode>,
  );
}

void boot();
