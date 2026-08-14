/// <reference types="vite/client" />

interface ImportMetaEnv {
  readonly VITE_SEPOLIA_RPC?: string;
  readonly VITE_HOOK_ADDRESS?: string;
  readonly VITE_ENTROPY_ADDRESS?: string;
  readonly VITE_EXPLORER?: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
