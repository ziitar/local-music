-- Migration: 008_add_song_disk_no
-- Date: 2026-07-26
-- Author: ziitar
--
-- Adds a per-song disc number so multi-disc albums (CUE "CD1/CD2", tagged
-- disc numbers) can record which disc each track belongs to.
--
-- Note: album-level disc count already lives in albums.disk_total; the disc
-- *number* is a per-track attribute and therefore belongs on songs.
-- Ordering by disk_no is intentionally NOT changed here.

ALTER TABLE songs
ADD COLUMN IF NOT EXISTS disk_no INTEGER;
