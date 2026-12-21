import path from "node:path";
import type { NextConfig } from "next";

// Stage 6 imports shared TypeScript contracts from the monorepo root.
// Set Turbopack's workspace root so those files are included in the build graph.
const nextConfig: NextConfig = {
  turbopack: {
    root: path.resolve(process.cwd(), "../.."),
  },
};

export default nextConfig;
