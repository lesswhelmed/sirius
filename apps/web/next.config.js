/* global process */
import { readFileSync, realpathSync } from "node:fs";
import { join, relative } from "node:path";
import { DEV_HOSTS } from "@repo/auth/dev-hosts";

const buildDir = process.env.BUILD_DIR || ".next";
const startingDeployedBuild = buildDir === ".next-builds/current";
// Resolve the pointer at startup so a process never reads chunks through a symlink
// that can change while it is still handling requests. Keep the artifact's real ID
// on rollback, including legacy artifacts built without a deployment ID.
const distDir = startingDeployedBuild
	? relative(realpathSync(process.cwd()), realpathSync(buildDir))
	: buildDir;
const deploymentId = startingDeployedBuild
	? JSON.parse(readFileSync(join(distDir, "required-server-files.json"), "utf8"))
			.config.deploymentId
	: undefined;

/** @type {import('next').NextConfig} */
const nextConfig = {
	distDir,
	deploymentId,
	cacheComponents: true,
	// Prefetch one reusable static App Shell per route; URL-specific data
	// (params/searchParams) streams in after navigation. Requires cacheComponents.
	partialPrefetching: true,
	// Local dev is served behind portless in LAN mode at https://sirius.local
	// (this Mac, the iOS Simulator, and physical devices over mDNS; proxy
	// forwards to next dev on :3000). LAN mode serves ONLY the .local name;
	// sirius.localhost is the non-LAN-mode name, kept whitelisted so switching
	// modes is an env change. Next 16 rejects cross-origin dev requests from
	// unlisted hostnames. The names come from the ONE source of truth shared
	// with better-auth's trusted origins: packages/auth/dev-hosts.js.
	// 10.0.2.2 is the Android emulator's alias for the Mac host loopback — it
	// hits `next dev` on :3000 directly (portless off). See
	// apps/mobile/docs/ANDROID-PARITY.md.
	allowedDevOrigins: [...DEV_HOSTS, "10.0.2.2"],
	images: {
		remotePatterns: [
			{
				protocol: "https",
				hostname: "*.cdninstagram.com",
			},
		],
	},
	turbopack: {
		// Suppress a benign Output File Tracing (NFT) warning. lib/originals/
		// originals-paths.ts resolves the PRIVATE originals/archives roots via
		// `resolve(process.cwd(), "..", "..", ...)` at request time. @vercel/nft
		// statically folds that to the repo root and traces the whole project,
		// then reports "Encountered unexpected file in NFT list" against this
		// config. The path math is intentional and runtime-only (nothing is
		// imported from those dirs), and this app deploys via `bun run start`
		// (pm2), not `output: standalone`, so the NFT list is never consumed. The
		// documented `/* turbopackIgnore */` magic comment does not suppress this
		// NFT issue in Next 16.2.x, so we scope-suppress the issue itself.
		ignoreIssue: [
			{
				path: "**/next.config.js",
				title: "Encountered unexpected file in NFT list",
			},
		],
	},
};

export default nextConfig;
