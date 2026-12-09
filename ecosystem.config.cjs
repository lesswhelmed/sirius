"use strict";

// PM2 process manifest for sirius-2-simple.
//   sirius-web    — Next.js production server (apps/web)
//   sirius-worker — long-running ingest worker daemon (apps/worker)
//   sirius-mcp    — MCP corpus server (apps/mcp), Bun HTTP on port 3005
//
// All three inherit the repo-root .env: Bun auto-loads `.env` from each app's
// cwd, and apps/{web,worker,mcp}/.env are git-tracked symlinks to ../../.env
// (deploy.sh's preflight re-creates a missing one).
// Override SIRIUS_DEPLOY_ROOT for non-standard install paths.

const path = require("node:path");

const ROOT = process.env.SIRIUS_DEPLOY_ROOT || path.resolve(__dirname);

module.exports = {
	apps: [
		{
			name: "sirius-web",
			script: "bun",
			// Bind to loopback only: Caddy is the sole public entry point.
			args: "run start -H 127.0.0.1",
			interpreter: "none",
			cwd: path.join(ROOT, "apps", "web"),
			env: {
				NODE_ENV: "production",
				// Shared server: copt-dev owns 3000; sirius-web = 3003.
				PORT: 3003,
				// `next start` resolves distDir from BUILD_DIR (see apps/web/next.config.js),
				// so it serves the build symlinked at .next-builds/current.
				BUILD_DIR: ".next-builds/current",
			},
			instances: 1,
			exec_mode: "fork",
			max_memory_restart: "1024M",
			log_date_format: "YYYY-MM-DD HH:mm:ss Z",
			error_file: "/home/deploy/logs/sirius-web-error.log",
			out_file: "/home/deploy/logs/sirius-web-out.log",
			merge_logs: true,
		},
		{
			name: "sirius-worker",
			script: "bun",
			args: "run start",
			interpreter: "none",
			cwd: path.join(ROOT, "apps", "worker"),
			env: {
				NODE_ENV: "production",
			},
			instances: 1,
			exec_mode: "fork",
			max_memory_restart: "1024M",
			log_date_format: "YYYY-MM-DD HH:mm:ss Z",
			error_file: "/home/deploy/logs/sirius-worker-error.log",
			out_file: "/home/deploy/logs/sirius-worker-out.log",
			merge_logs: true,
		},
		{
			name: "sirius-mcp",
			script: "bun",
			args: "run start",
			interpreter: "none",
			cwd: path.join(ROOT, "apps", "mcp"),
			env: {
				NODE_ENV: "production",
				// Shared server port map: copt-dev 3000, sirius-web 3003, sirius-mcp 3005.
				MCP_PORT: 3005,
				MCP_HOSTNAME: "127.0.0.1",
			},
			instances: 1,
			exec_mode: "fork",
			max_memory_restart: "1024M",
			log_date_format: "YYYY-MM-DD HH:mm:ss Z",
			error_file: "/home/deploy/logs/sirius-mcp-error.log",
			out_file: "/home/deploy/logs/sirius-mcp-out.log",
			merge_logs: true,
		},
	],
};
