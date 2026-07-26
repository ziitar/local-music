import { Context, Router } from "@oak/oak";
import { sql } from "../services/db.ts";
import { scanMusicFiles } from "../services/scanner.ts";
import { parseBitrate } from "../utils/metadataCleaner.ts";
import { requireAdmin } from "../middleware/admin.ts";
import { analyzeLoudness } from "../utils/loudnessAnalyzer.ts";

const router = new Router();

// Global map to track active ffmpeg streams (CUE + transcode) for interrupt handling
const activeStreams = new Map<string, Deno.ChildProcess>();

/** Subset of the songs row needed for streaming. */
interface StreamSong {
  id: number;
  title: string;
  file_path: string;
  format: string;
  quality: string;
  original_bitrate: number | null;
  is_cue_track: boolean;
  cue_file_path: string | null;
  track_start_time: number | null;
  track_end_time: number | null;
}

// 读取配置文件获取ffmpeg路径
function getFfmpegPath(): string | null {
  try {
    return Deno.env.get("FFMPEG_PATH") || null;
  } catch {
    return null;
  }
}

// Get music source paths from database config table
async function getMusicConfig(): Promise<{ sources: string[]; exclude: string[] }> {
  try {
    const result = await sql`
      SELECT key, value FROM config WHERE key IN ('music_sources', 'exclude_paths')
    `;

    console.log("Database config result:", JSON.stringify(result));

    const config: { sources: string[]; exclude: string[] } = { sources: [], exclude: [] };

    for (const row of result) {
      const value = row.value;
      console.log(`Config row: key=${row.key}, value=${JSON.stringify(value)}`);

      // Handle JSONB value - could be string, object, or array
      let parsedValue = value;
      if (typeof value === 'string') {
        try {
          parsedValue = JSON.parse(value);
        } catch {
          parsedValue = [];
        }
      }

      // Ensure values are arrays for these keys
      if (row.key === 'music_sources' && Array.isArray(parsedValue)) {
        config.sources = parsedValue.filter((v): v is string => typeof v === 'string');
      } else if (row.key === 'exclude_paths' && Array.isArray(parsedValue)) {
        config.exclude = parsedValue.filter((v): v is string => typeof v === 'string');
      }
    }

    console.log("Final config from database:", JSON.stringify(config));
    return config;
  } catch (error) {
    console.error("Database config error:", error);
    return { sources: [], exclude: [] };
  }
}

router.post("/api/songs/scan", requireAdmin, async (ctx) => {
  try {
    const { sources, exclude } = await getMusicConfig();

    console.log(`Scan request - Sources: ${JSON.stringify(sources)}, Exclude: ${JSON.stringify(exclude)}`);

    if (sources.length === 0) {
      ctx.response.status = 400;
      ctx.response.body = {
        success: false,
        message: "No source paths configured",
      };
      return;
    }

    let totalScanned = 0;
    let totalAdded = 0;
    let totalSkipped = 0;

    // Scan each source path
    for (const sourcePath of sources) {
      console.log(`Scanning source path: ${sourcePath}`);
      const result = await scanMusicFiles(sourcePath, exclude);
      totalScanned += result.scanned;
      totalAdded += result.added;
      totalSkipped += result.skipped || 0;
    }

    ctx.response.status = 200;
    ctx.response.body = {
      success: true,
      message: `Scanned ${totalScanned} items, added ${totalAdded} new songs, skipped ${totalSkipped} unchanged`,
      scanned: totalScanned,
      added: totalAdded,
      skipped: totalSkipped,
    };
  } catch (error) {
    console.error("Scan error:", error);
    ctx.response.status = 500;
    ctx.response.body = { success: false, message: `Scan failed: ${error}` };
  }
});

/**
 * POST /api/songs/analyze-loudness
 * Batch analyze loudness for all songs missing loudness data.
 * Admin only. Runs in background, returns immediately.
 */
router.post("/api/songs/analyze-loudness", requireAdmin, async (ctx) => {
  try {
    const songs = await sql`
      SELECT id, title, file_path, is_cue_track
      FROM songs
      WHERE integrated_loudness IS NULL
      ORDER BY id
    `;

    if (songs.length === 0) {
      ctx.response.body = { success: true, message: "All songs already have loudness data", analyzed: 0 };
      return;
    }

    ctx.response.body = {
      success: true,
      message: `Starting loudness analysis for ${songs.length} songs`,
      total: songs.length,
    };

    // Run analysis in background (respond immediately)
    (async () => {
      let analyzed = 0;
      let failed = 0;
      for (const song of songs) {
        try {
          const audioPath = song.is_cue_track
            ? song.file_path.split("#track-")[0]
            : song.file_path;
          const loudness = await analyzeLoudness(audioPath);
          if (loudness) {
            await sql`
              UPDATE songs
              SET integrated_loudness = ${loudness.integratedLoudness},
                  true_peak = ${loudness.truePeak}
              WHERE id = ${song.id}
            `;
            analyzed++;
            console.log(`[loudness] ${analyzed}/${songs.length} — "${song.title}": ${loudness.integratedLoudness} LUFS`);
          } else {
            failed++;
          }
        } catch (err) {
          failed++;
          console.warn(`[loudness] Failed for "${song.title}":`, err);
        }
      }
      console.log(`[loudness] Batch complete: ${analyzed} analyzed, ${failed} failed`);
    })();
  } catch (error) {
    console.error("Loudness analysis error:", error);
    ctx.response.status = 500;
    ctx.response.body = { success: false, message: `Analysis failed: ${error}` };
  }
});

router.get("/api/songs", async (ctx) => {
  const url = new URL(ctx.request.url);
  const page = parseInt(url.searchParams.get("page") || "1");
  const limit = parseInt(url.searchParams.get("limit") || "50");
  const search = url.searchParams.get("search") || "";
  const quality = url.searchParams.get("quality") || "";
  const artist = url.searchParams.get("artist") || "";

  const offset = (page - 1) * limit;

  // Query with multiple artists via subquery
  let query = sql`
    SELECT s.id, s.title,
           COALESCE((
             SELECT string_agg(ar2.name, ', ' ORDER BY sa2.position)
             FROM song_artists sa2
             JOIN artists ar2 ON sa2.artist_id = ar2.id
             WHERE sa2.song_id = s.id
           ), 'Unknown Artist') as artist,
           COALESCE(al.title, 'Unknown Album') as album,
           s.duration, s.quality, s.file_size, s.format, s.created_at,
           s.is_cue_track, s.cue_file_path, s.track_start_time, track_end_time,
           s.cover_image, s.integrated_loudness, s.true_peak
    FROM songs s
    LEFT JOIN albums al ON s.album_id = al.id
    WHERE 1=1
  `;

  if (search) {
    query = sql`${query} AND (s.title ILIKE ${"%" + search + "%"} OR EXISTS (
      SELECT 1 FROM song_artists sa2 JOIN artists ar2 ON sa2.artist_id = ar2.id
      WHERE sa2.song_id = s.id AND ar2.name ILIKE ${"%" + search + "%"}
    ) OR al.title ILIKE ${"%" + search + "%"})`;
  }

  if (quality) {
    query = sql`${query} AND s.quality = ${quality}`;
  }

  if (artist) {
    query = sql`${query} AND EXISTS (
      SELECT 1 FROM song_artists sa2 JOIN artists ar2 ON sa2.artist_id = ar2.id
      WHERE sa2.song_id = s.id AND ar2.name = ${artist}
    )`;
  }

  query =
    sql`${query} ORDER BY s.created_at DESC LIMIT ${limit} OFFSET ${offset}`;

  // Separate count query
  let countQuery = sql`
    SELECT COUNT(*) as total FROM songs s
    LEFT JOIN albums al ON s.album_id = al.id
    WHERE 1=1
  `;

  if (search) {
    countQuery = sql`${countQuery} AND (s.title ILIKE ${
      "%" + search + "%"
    } OR EXISTS (
      SELECT 1 FROM song_artists sa2 JOIN artists ar2 ON sa2.artist_id = ar2.id
      WHERE sa2.song_id = s.id AND ar2.name ILIKE ${"%" + search + "%"}
    ) OR al.title ILIKE ${"%" + search + "%"})`;
  }
  if (quality) {
    countQuery = sql`${countQuery} AND s.quality = ${quality}`;
  }
  if (artist) {
    countQuery = sql`${countQuery} AND EXISTS (
      SELECT 1 FROM song_artists sa2 JOIN artists ar2 ON sa2.artist_id = ar2.id
      WHERE sa2.song_id = s.id AND ar2.name = ${artist}
    )`;
  }

  const songs = (await query).map((s: Record<string, unknown>) => ({
    ...s,
    file_size: Number(s.file_size),
  }));
  const countResult = await countQuery;
  const total = Number(countResult[0]?.total || 0);

  ctx.response.body = {
    songs,
    pagination: {
      page,
      limit,
      total,
      totalPages: Math.ceil(total / limit),
    },
  };
});

router.get("/api/songs/:id", async (ctx) => {
  const id = parseInt(ctx.params.id);

  if (isNaN(id)) {
    ctx.response.status = 400;
    ctx.response.body = { message: "Invalid song ID" };
    return;
  }

  const result = await sql`
    SELECT s.id, s.title,
           COALESCE((
             SELECT string_agg(ar2.name, ', ' ORDER BY sa2.position)
             FROM song_artists sa2
             JOIN artists ar2 ON sa2.artist_id = ar2.id
             WHERE sa2.song_id = s.id
           ), 'Unknown Artist') as artist,
           COALESCE(al.title, 'Unknown Album') as album,
           s.duration, s.file_path, s.quality, s.file_size, s.format, s.created_at,
           s.is_cue_track, s.cue_file_path, s.track_start_time, s.track_end_time,
           s.cover_image, s.integrated_loudness, s.true_peak
    FROM songs s
    LEFT JOIN albums al ON s.album_id = al.id
    WHERE s.id = ${id}
  `;

  if (result.length === 0) {
    ctx.response.status = 404;
    ctx.response.body = { message: "Song not found" };
    return;
  }

  ctx.response.body = {
    ...result[0],
    file_size: Number(result[0].file_size),
  };
});

router.get("/api/songs/:id/stream", async (ctx) => {
  const id = parseInt(ctx.params.id);
  const requestedBitrate = ctx.request.url.searchParams.get("bitrate");
  // In-track seek offset (seconds). Used for ffmpeg-backed streams (CUE tracks
  // and transcoded output) which cannot be byte-range seeked.
  const seekParam = ctx.request.url.searchParams.get("seek");
  const seekSeconds = seekParam ? Math.max(0, parseFloat(seekParam) || 0) : 0;

  if (isNaN(id)) {
    ctx.response.status = 400;
    ctx.response.body = { message: "Invalid song ID" };
    return;
  }

  const result = await sql`
    SELECT s.id, s.title, s.file_path, s.format, s.quality, s.original_bitrate,
           s.is_cue_track, s.cue_file_path, s.track_start_time, s.track_end_time
    FROM songs s
    WHERE s.id = ${id}
  `;

  if (result.length === 0) {
    ctx.response.status = 404;
    ctx.response.body = { message: "Song not found" };
    return;
  }

  const song = result[0] as StreamSong;

  try {
    // Handle bitrate transcoding request for regular files.
    // Only transcode when target is strictly lower than original; otherwise
    // fall through to streaming the original file.
    if (requestedBitrate && !song.is_cue_track && song.original_bitrate) {
      const targetBitrate = parseBitrate(requestedBitrate);
      if (targetBitrate > 0 && targetBitrate < song.original_bitrate) {
        await streamTranscoded(ctx, song, targetBitrate, seekSeconds);
        return;
      }
    }

    // 处理整轨音乐（CUE音轨）
    if (song.is_cue_track) {
      const targetBitrate = requestedBitrate
        ? parseBitrate(requestedBitrate)
        : null;
      await streamCueTrack(ctx, song, targetBitrate, seekSeconds);
      return;
    }

    // 普通单曲播放（原生 Range 支持，seek 由字节范围完成）
    await streamRegularFile(ctx, song);
  } catch (error) {
    console.error("Stream error:", error);
    ctx.response.status = 500;
    ctx.response.body = { message: "Failed to stream file" };
  }
});

/**
 * Stream a bounded slice of an open file in 64 KiB chunks, always closing the
 * descriptor on completion, cancel, or error. `totalBytes` caps how much is
 * read from the current file position — memory stays O(chunk), not O(file).
 */
function boundedFileStream(
  file: Deno.FsFile,
  totalBytes: number,
): ReadableStream<Uint8Array> {
  const CHUNK = 64 * 1024;
  let remaining = totalBytes;
  let closed = false;
  const closeOnce = () => {
    if (closed) return;
    closed = true;
    try {
      file.close();
    } catch {
      // Already closed.
    }
  };

  return new ReadableStream({
    async pull(controller) {
      if (remaining <= 0) {
        closeOnce();
        controller.close();
        return;
      }
      const buffer = new Uint8Array(Math.min(CHUNK, remaining));
      let bytesRead: number | null;
      try {
        bytesRead = await file.read(buffer);
      } catch (error) {
        closeOnce();
        controller.error(error);
        return;
      }
      if (bytesRead === null) {
        closeOnce();
        controller.close();
        return;
      }
      remaining -= bytesRead;
      controller.enqueue(
        bytesRead === buffer.length ? buffer : buffer.subarray(0, bytesRead),
      );
      if (remaining <= 0) {
        closeOnce();
        controller.close();
      }
    },
    cancel() {
      closeOnce();
    },
  });
}

/**
 * Spawn ffmpeg with `args`, pipe stdout to the HTTP response, and guarantee the
 * child is killed and reaped (`await process.status`) on completion, client
 * cancel, or error — preventing zombie processes and leaked pipes. stderr is
 * drained concurrently so ffmpeg never blocks on a full stderr buffer.
 * Returns false (and sets a 500 body) if ffmpeg could not be started.
 */
function pipeFfmpegToResponse(
  ctx: Context,
  args: string[],
  streamId: string,
  headers: Record<string, string>,
): boolean {
  const ffmpegPath = getFfmpegPath();
  if (!ffmpegPath) {
    ctx.response.status = 500;
    ctx.response.body = { message: "FFmpeg not configured" };
    return false;
  }

  let process: Deno.ChildProcess;
  try {
    process = new Deno.Command(ffmpegPath, {
      args,
      stdout: "piped",
      stderr: "piped",
    }).spawn();
  } catch (error) {
    console.error("Failed to spawn ffmpeg:", error);
    ctx.response.status = 500;
    ctx.response.body = { message: "Failed to start transcoding" };
    return false;
  }

  activeStreams.set(streamId, process);

  ctx.response.status = 200;
  for (const [key, value] of Object.entries(headers)) {
    ctx.response.headers.set(key, value);
  }

  const reader = process.stdout.getReader();
  let finished = false;
  const finish = async () => {
    if (finished) return;
    finished = true;
    try {
      reader.releaseLock();
    } catch {
      // Lock already released.
    }
    try {
      process.kill();
    } catch {
      // Process already exited.
    }
    // Reap the child so its handle and pipes are released.
    try {
      await process.status;
    } catch {
      // Already reaped.
    }
    activeStreams.delete(streamId);
  };

  // Drain stderr concurrently; surface genuine ffmpeg errors only.
  (async () => {
    const decoder = new TextDecoder();
    const stderrReader = process.stderr.getReader();
    try {
      while (!finished) {
        const { done, value } = await stderrReader.read();
        if (done) break;
        const msg = decoder.decode(value);
        if (/error/i.test(msg)) {
          console.error(`FFmpeg [${streamId}]:`, msg.trim());
        }
      }
    } catch {
      // stderr closed / process killed.
    } finally {
      try {
        stderrReader.releaseLock();
      } catch {
        // Lock already released.
      }
    }
  })();

  ctx.response.body = new ReadableStream({
    async pull(controller) {
      try {
        const { done, value } = await reader.read();
        if (finished) return;
        if (done) {
          controller.close();
          await finish();
        } else {
          controller.enqueue(value);
        }
      } catch (error) {
        if (!finished) {
          console.error(`FFmpeg stream error [${streamId}]:`, error);
        }
        try {
          controller.close();
        } catch {
          // Already closed.
        }
        await finish();
      }
    },
    async cancel() {
      await finish();
    },
  });

  return true;
}

/**
 * 流式传输普通音频文件（支持 Range 断点续传 / 拖动，内存占用恒定）
 */
async function streamRegularFile(ctx: Context, song: StreamSong) {
  const file = await Deno.open(song.file_path, { read: true });
  let fileSize: number;
  try {
    fileSize = (await file.stat()).size;
  } catch (error) {
    file.close();
    throw error;
  }

  const contentType = getContentType(song.format);
  const range = ctx.request.headers.get("range");
  // Cap open-ended range requests so a bare "bytes=0-" returns a chunk rather
  // than the whole file — keeps players responsive while seeking.
  const DEFAULT_CHUNK_SIZE = 2 * 1024 * 1024;

  if (range) {
    const parts = range.replace(/bytes=/, "").split("-");
    let start = parseInt(parts[0], 10);
    if (isNaN(start)) start = 0;

    let end = parts[1] && parts[1].trim() !== ""
      ? parseInt(parts[1], 10)
      : Math.min(start + DEFAULT_CHUNK_SIZE - 1, fileSize - 1);
    if (isNaN(end) || end >= fileSize) end = fileSize - 1;

    // Unsatisfiable range → 416
    if (start < 0 || start >= fileSize || start > end) {
      file.close();
      ctx.response.status = 416;
      ctx.response.headers.set("Content-Range", `bytes */${fileSize}`);
      ctx.response.body = { message: "Requested range not satisfiable" };
      return;
    }

    await file.seek(start, Deno.SeekMode.Start);
    const chunkSize = end - start + 1;

    ctx.response.status = 206;
    ctx.response.headers.set(
      "Content-Range",
      `bytes ${start}-${end}/${fileSize}`,
    );
    ctx.response.headers.set("Accept-Ranges", "bytes");
    ctx.response.headers.set("Content-Length", chunkSize.toString());
    ctx.response.headers.set("Content-Type", contentType);
    ctx.response.body = boundedFileStream(file, chunkSize);
  } else {
    ctx.response.status = 200;
    ctx.response.headers.set("Content-Length", fileSize.toString());
    ctx.response.headers.set("Content-Type", contentType);
    ctx.response.headers.set("Accept-Ranges", "bytes");
    ctx.response.body = boundedFileStream(file, fileSize);
  }
}

/**
 * 使用 ffmpeg 流式传输整轨(CUE)音乐中的特定音轨。
 * 支持转码与音轨内 seek（seekSeconds，秒）——ffmpeg 用 -ss/-t 精确截取片段，
 * 进程生命周期由 pipeFfmpegToResponse 统一管理（防止僵尸进程/管道泄漏）。
 */
async function streamCueTrack(
  ctx: Context,
  song: StreamSong,
  targetBitrate: number | null,
  seekSeconds: number,
) {
  // 提取源音频文件路径（去掉 #track- 后缀）
  const sourceFile = song.file_path.split("#track-")[0];
  const trackStart = song.track_start_time ?? 0;
  const trackEnd = song.track_end_time; // 绝对秒；最后一轨可能为 null
  const trackDuration = trackEnd != null
    ? Math.max(0, trackEnd - trackStart)
    : null;

  // 检查源文件是否存在
  try {
    await Deno.stat(sourceFile);
  } catch {
    ctx.response.status = 404;
    ctx.response.body = { message: "Source audio file not found" };
    return;
  }

  // 归一化并夹紧音轨内 seek 偏移
  let offset = seekSeconds > 0 ? seekSeconds : 0;
  if (trackDuration != null && offset > trackDuration) {
    offset = Math.max(0, trackDuration - 1);
  }
  const startTime = trackStart + offset;
  const remaining = trackDuration != null
    ? Math.max(0, trackDuration - offset)
    : null;

  // 判断是否需要转码（目标比特率小于原始比特率）
  const originalBitrate = song.original_bitrate || 1411; // 无损默认按 CD 比特率
  const shouldTranscode = !!targetBitrate && targetBitrate > 0 &&
    targetBitrate < originalBitrate;

  const { format: outputFormat, codec } = getFfmpegFormat(song.format);
  const args = [
    "-hwaccel", "vaapi", // Intel GPU 硬件加速
    "-ss", startTime.toString(), // 起始时间（音轨起点 + seek 偏移）
    ...(remaining != null ? ["-t", remaining.toString()] : []), // 截取时长
    "-i", sourceFile,
    ...(shouldTranscode ? ["-b:a", `${targetBitrate}k`] : []),
    "-f", shouldTranscode ? "mp3" : outputFormat,
    "-acodec", shouldTranscode ? "libmp3lame" : codec,
    "-vn",
    "-map_metadata", "-1",
    "-",
  ];

  if (shouldTranscode) {
    console.log(
      `Transcoding CUE track ${song.id} → ${targetBitrate}kbps (offset ${offset}s)`,
    );
  }

  // 响应头（APE 输出为 FLAC，转码时输出 MP3）
  const contentType = shouldTranscode
    ? "audio/mpeg"
    : song.format === ".ape"
    ? "audio/flac"
    : getContentType(song.format);

  pipeFfmpegToResponse(ctx, args, `${song.id}_${Date.now()}`, {
    "Content-Type": contentType,
    "Accept-Ranges": "none", // ffmpeg 流不支持字节 range，seek 走 ?seek= 参数
    "Cache-Control": "no-cache",
  });
}

/**
 * 使用 ffmpeg 转码普通音频文件（降低比特率），支持可选的 seek 偏移。
 */
async function streamTranscoded(
  ctx: Context,
  song: StreamSong,
  targetBitrate: number,
  seekSeconds: number,
) {
  // 检查源文件是否存在
  try {
    await Deno.stat(song.file_path);
  } catch {
    ctx.response.status = 404;
    ctx.response.body = { message: "Source audio file not found" };
    return;
  }

  // Use -map_metadata -1 to skip metadata for faster transcoding.
  const args = [
    "-hwaccel", "vaapi", // Intel GPU 硬件加速
    ...(seekSeconds > 0 ? ["-ss", seekSeconds.toString()] : []),
    "-i", song.file_path,
    "-map_metadata", "-1",
    "-b:a", `${targetBitrate}k`,
    "-f", "mp3",
    "-vn",
    "-",
  ];

  console.log(
    `Transcoding song ${song.id} → ${targetBitrate}kbps` +
      (seekSeconds > 0 ? ` (from ${seekSeconds}s)` : ""),
  );

  pipeFfmpegToResponse(ctx, args, `transcode_${song.id}_${Date.now()}`, {
    "Content-Type": "audio/mpeg",
    "Accept-Ranges": "none",
    "Cache-Control": "no-cache",
  });
}

/**
 * 停止指定歌曲的所有活动流
 */
router.post("/api/songs/stop-stream", async (ctx) => {
  const body = await ctx.request.body.json();
  const songId = body?.songId;

  if (!songId) {
    ctx.response.status = 400;
    ctx.response.body = { message: "songId is required" };
    return;
  }

  let stopped = false;
  for (const [id, proc] of activeStreams) {
    if (id.startsWith(`${songId}_`) || id.startsWith(`transcode_${songId}_`)) {
      try {
        proc.kill();
        stopped = true;
      } catch {
        // 进程可能已结束
      }
      // Reap and untrack regardless of whether kill() threw.
      proc.status.catch(() => {});
      activeStreams.delete(id);
    }
  }

  ctx.response.body = {
    message: stopped ? "Stream stopped" : "No active stream",
  };
});

/**
 * 获取ffmpeg格式参数和编码设置
 * 返回 { format: 输出格式, codec: 编码器 }
 * codec 为 'copy' 表示直接复制，为其他值表示需要重新编码
 */
function getFfmpegFormat(format: string): { format: string; codec: string } {
  const formats: Record<string, { format: string; codec: string }> = {
    ".mp3": { format: "mp3", codec: "copy" },
    ".flac": { format: "flac", codec: "copy" },
    ".wav": { format: "wav", codec: "copy" },
    ".ogg": { format: "ogg", codec: "copy" },
    ".m4a": { format: "ipod", codec: "copy" },
    ".aac": { format: "adts", codec: "copy" },
    ".wma": { format: "asf", codec: "copy" },
    ".ape": { format: "flac", codec: "flac" }, // APE需要转码为FLAC（无损转换）
    ".wv": { format: "wv", codec: "copy" },
  };
  return formats[format] ?? { format: "mp3", codec: "libmp3lame" };
}

router.delete("/api/songs/:id", async (ctx) => {
  const id = parseInt(ctx.params.id);

  if (isNaN(id)) {
    ctx.response.status = 400;
    ctx.response.body = { message: "Invalid song ID" };
    return;
  }

  await sql`DELETE FROM songs WHERE id = ${id}`;

  ctx.response.body = { message: "Song deleted" };
});

function getContentType(format: string): string {
  const types: Record<string, string> = {
    mp3: "audio/mpeg",
    flac: "audio/flac",
    wav: "audio/wav",
    ogg: "audio/ogg",
    m4a: "audio/mp4",
    aac: "audio/aac",
    wma: "audio/x-ms-wma",
    ape: "audio/ape",
    wv: "audio/x-wavpack",
  };
  // 移除可能的点前缀
  const cleanFormat = format.replace(/^\./, "");
  return types[cleanFormat] || "audio/mpeg";
}

export default router;
