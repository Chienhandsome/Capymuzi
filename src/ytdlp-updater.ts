import { execFile } from "node:child_process";
import { renameSync } from "node:fs";
import { chmod, copyFile, rm } from "node:fs/promises";
import { dirname, extname, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { promisify } from "node:util";
import { activeYtdlpProcesses, ytdlpPath } from "./youtube.js";

const run = promisify(execFile);

const UPDATE_INTERVAL_MS = 24 * 60 * 60 * 1_000;
const RETRY_INTERVAL_MS = 60 * 60 * 1_000;
const IDLE_POLL_MS = 15_000;

// Same directory as the live binary, so the final rename is atomic.
const stagingPath = join(dirname(ytdlpPath), `yt-dlp-staging${extname(ytdlpPath)}`);

async function readVersion(path: string, signal: AbortSignal): Promise<string> {
  const { stdout } = await run(path, ["--version"], { signal, timeout: 60_000, windowsHide: true });
  const version = stdout.trim();
  if (!/^\d{4}\.\d{2}\.\d{2}/.test(version)) throw new Error(`Unexpected yt-dlp version output: "${version}"`);
  return version;
}

/**
 * `yt-dlp -U` overwrites its own file in place on Linux, which can break a song
 * that is still streaming or leave a truncated binary behind if the bot is
 * killed. Update a copy instead, check that it runs, then swap it in once no
 * yt-dlp process is using the live file.
 */
async function updateYtdlp(signal: AbortSignal): Promise<void> {
  try {
    await rm(stagingPath, { force: true });
    await copyFile(ytdlpPath, stagingPath);
    await chmod(stagingPath, 0o755);
    const currentVersion = await readVersion(stagingPath, signal);
    await run(stagingPath, ["-U"], { signal, timeout: 5 * 60_000, windowsHide: true });
    const newVersion = await readVersion(stagingPath, signal);

    if (newVersion === currentVersion) {
      console.log(`yt-dlp ${currentVersion} is up to date.`);
      return;
    }

    while (activeYtdlpProcesses() > 0) await delay(IDLE_POLL_MS, undefined, { signal });
    // Synchronous on purpose: nothing can start yt-dlp between the check and the swap.
    renameSync(stagingPath, ytdlpPath);
    console.log(`Updated yt-dlp ${currentVersion} -> ${newVersion}.`);
  } finally {
    await rm(stagingPath, { force: true }).catch(() => undefined);
  }
}

/** Updates yt-dlp now and then once a day, without blocking the bot. */
export function startYtdlpAutoUpdate(): { stop(): void } {
  const controller = new AbortController();
  const { signal } = controller;

  void (async () => {
    while (!signal.aborted) {
      let waitMs = UPDATE_INTERVAL_MS;
      try {
        await updateYtdlp(signal);
      } catch (error) {
        if (signal.aborted) return;
        console.error("Cannot update yt-dlp, keeping the current version:", error);
        waitMs = RETRY_INTERVAL_MS;
      }
      await delay(waitMs, undefined, { signal }).catch(() => undefined);
    }
  })();

  return { stop: () => controller.abort() };
}
