package com.tiktoknas.service;

import com.tiktoknas.model.Favorite;
import com.tiktoknas.model.PlayHistory;
import com.tiktoknas.model.Video;
import com.tiktoknas.repository.FavoriteRepository;
import com.tiktoknas.repository.PlayHistoryRepository;
import com.tiktoknas.repository.VideoRepository;
import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Stream;

/**
 * Duplicate-video cleanup.
 *
 * Safety model:
 *  - preview() is read-only — it never touches files or the DB.
 *  - Duplicates are detected by a metadata fingerprint (size + duration + codec +
 *    resolution) AND, for locally readable files, a sample content hash (head + tail).
 *    Videos that cannot be hash-verified are never auto-removed.
 *  - Within each confirmed group the EARLIEST-added copy is kept (as requested:
 *    remove the later-added duplicates).
 *  - apply() re-computes the whole plan server-side and only removes IDs that are
 *    still valid non-keeper duplicates. It MOVES files into a hidden recycle folder
 *    (.dedup_trash) instead of deleting them, so the operation is recoverable.
 *  - Favorites / watch progress of removed copies are transferred to the kept copy.
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class DedupService {

    private final VideoRepository videoRepository;
    private final FavoriteRepository favoriteRepository;
    private final PlayHistoryRepository historyRepository;
    private final SmbVideoScanService smbVideoScanService;

    @Value("${app.video-dir:/videos}")
    private String videoDir;

    @Value("${app.cover-dir:./data/covers}")
    private String coverDir;

    @Value("${app.hls-dir:./data/hls}")
    private String hlsDir;

    private static final String TRASH_FOLDER = ".dedup_trash";
    // 128 KiB head + tail is combined with exact size/duration/codec/resolution,
    // which makes a collision effectively impossible while keeping I/O fast on NAS mounts.
    private static final int SAMPLE_BYTES = 128 * 1024;

    // ── DTOs ────────────────────────────────────────────────────────────────

    @Data @NoArgsConstructor @AllArgsConstructor
    public static class DedupItem {
        private Long id;
        private String title;
        private String path;
        private String fileName;
        private Long size;
        private Long duration;
        private String createdAt;
        private boolean favorited;
        private boolean fileMissing;
    }

    @Data @NoArgsConstructor @AllArgsConstructor
    public static class DedupGroup {
        private String key;
        private String label;
        private DedupItem keep;
        private List<DedupItem> remove;
        private long reclaimBytes;
        private boolean verified;
    }

    @Data @NoArgsConstructor @AllArgsConstructor
    public static class DedupPreview {
        private int totalVideos;
        private int groupCount;
        private int removableCount;
        private long reclaimableBytes;
        private List<DedupGroup> groups;
        private String trashPath;
        private long trashFileCount;
        private long trashBytes;
        private boolean smbMode;
    }

    @Data @NoArgsConstructor @AllArgsConstructor
    public static class ApplyResult {
        private int removed;
        private long reclaimedBytes;
        private int skipped;
        private String trashPath;
    }

    @Data @NoArgsConstructor @AllArgsConstructor
    public static class TrashInfo {
        private long fileCount;
        private long bytes;
        private String path;
    }

    // ── internal plan ───────────────────────────────────────────────────────

    private static class Group {
        List<Video> keepList = new ArrayList<>();
        List<Video> removeList = new ArrayList<>();
        boolean verified;
        String key;
    }

    /** Recompute the dedup plan from the current DB + disk state. */
    private Map<String, Group> buildPlan() {
        boolean smbMode = smbVideoScanService.isSmbConfigured();
        List<Video> all = videoRepository.findAll();

        // Stage 1: metadata fingerprint buckets
        Map<String, List<Video>> byMeta = new LinkedHashMap<>();
        for (Video v : all) {
            byMeta.computeIfAbsent(metaKey(v), k -> new ArrayList<>()).add(v);
        }

        Map<String, Group> plan = new LinkedHashMap<>();
        for (Map.Entry<String, List<Video>> entry : byMeta.entrySet()) {
            if (entry.getValue().size() < 2) continue;

            // Stage 2: content-hash subgroups (local files only)
            Map<String, List<Video>> byHash = new LinkedHashMap<>();
            List<Video> unverified = new ArrayList<>();
            for (Video v : entry.getValue()) {
                String hash = smbMode ? null : sampleHash(v);
                if (hash == null) {
                    unverified.add(v);       // never auto-remove these
                } else {
                    byHash.computeIfAbsent(hash, k -> new ArrayList<>()).add(v);
                }
            }

            int sub = 0;
            for (Map.Entry<String, List<Video>> h : byHash.entrySet()) {
                List<Video> members = h.getValue();
                if (members.size() < 2) continue;
                // earliest added wins
                members.sort(Comparator.comparing(
                        (Video v) -> v.getCreatedAt() == null ? LocalDateTime.MAX : v.getCreatedAt()
                ).thenComparing(v -> v.getId() == null ? Long.MAX_VALUE : v.getId()));

                Group g = new Group();
                g.key = entry.getKey() + "#" + sub++;
                g.verified = true;
                g.keepList.add(members.get(0));
                g.removeList.addAll(members.subList(1, members.size()));
                plan.put(g.key, g);
            }
            // Unverified videos are reported but never removed. We fold them into a
            // flagged group so the user can see why they were skipped.
            if (!unverified.isEmpty() && unverified.size() >= 2) {
                List<Video> members = new ArrayList<>(unverified);
                members.sort(Comparator.comparing(
                        (Video v) -> v.getCreatedAt() == null ? LocalDateTime.MAX : v.getCreatedAt()
                ).thenComparing(v -> v.getId() == null ? Long.MAX_VALUE : v.getId()));
                Group g = new Group();
                g.key = entry.getKey() + "#unverified";
                g.verified = false;
                g.keepList.add(members.get(0));
                g.removeList.addAll(members.subList(1, members.size()));
                plan.put(g.key, g);
            }
        }
        return plan;
    }

    private String metaKey(Video v) {
        return String.join("|",
                String.valueOf(v.getSize()),
                String.valueOf(v.getDuration()),
                v.getCodec() == null ? "∅" : v.getCodec(),
                v.getResolution() == null ? "∅" : v.getResolution());
    }

    /** Sample hash of the first + last 1 MiB. Returns null if the file is not readable locally. */
    private String sampleHash(Video v) {
        if (smbVideoScanService.isSmbPath(v.getPath())) return null;
        Path file;
        try {
            file = Paths.get(v.getPath()).toRealPath();
            Path root = Paths.get(videoDir).toRealPath();
            if (!file.startsWith(root)) return null;
            if (!Files.isRegularFile(file)) return null;
        } catch (Exception e) {
            return null;
        }
        try {
            MessageDigest md = MessageDigest.getInstance("MD5");
            md.update(String.valueOf(v.getSize()).getBytes(StandardCharsets.UTF_8));
            long size = Files.size(file);
            int headLen = (int) Math.min(SAMPLE_BYTES, size);
            try (InputStream in = Files.newInputStream(file)) {
                byte[] buf = new byte[8192];
                int remaining = headLen, n;
                while (remaining > 0 && (n = in.read(buf, 0, Math.min(buf.length, remaining))) != -1) {
                    md.update(buf, 0, n);
                    remaining -= n;
                }
            }
                long tailStart = Math.max(headLen, size - SAMPLE_BYTES);
            try (RandomAccessFile raf = new RandomAccessFile(file.toFile(), "r")) {
                raf.seek(tailStart);
                byte[] buf = new byte[8192];
                long remaining = size - tailStart;
                int n;
                while (remaining > 0 && (n = raf.read(buf, 0, (int) Math.min(buf.length, remaining))) != -1) {
                    md.update(buf, 0, n);
                    remaining -= n;
                }
            }
            return hex(md.digest());
        } catch (Exception e) {
            log.warn("Hash failed for {}: {}", v.getPath(), e.getMessage());
            return null;
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) sb.append(String.format("%02x", b & 0xff));
        return sb.toString();
    }

    private long progressOf(Long id) {
        if (id == null) return 0;
        return historyRepository.findByVideoId(id)
                .map(h -> h.getProgress() == null ? 0L : h.getProgress()).orElse(0L);
    }

    // Caches used only during a single preview() call to avoid N+1 DB queries.
    private Set<Long> favoriteIdsCache;
    private boolean fileMissingCheckEnabled;

    private void prepareItemCaches() {
        favoriteIdsCache = new HashSet<>();
        for (Favorite f : favoriteRepository.findAll()) {
            if (f.getVideoId() != null) favoriteIdsCache.add(f.getVideoId());
        }
        fileMissingCheckEnabled = !smbVideoScanService.isSmbConfigured();
    }

    private DedupItem toItem(Video v) {
        String fileName = v.getPath() == null ? "" : v.getPath().substring(Math.max(0, v.getPath().lastIndexOf('/') + 1));
        boolean missing = false;
        if (fileMissingCheckEnabled && v.getPath() != null && !smbVideoScanService.isSmbPath(v.getPath())) {
            try {
                missing = !Files.isRegularFile(Paths.get(v.getPath()));
            } catch (Exception e) {
                missing = true;
            }
        }
        return new DedupItem(
                v.getId(), v.getTitle(), v.getPath(), fileName, v.getSize(), v.getDuration(),
                v.getCreatedAt() == null ? "" : v.getCreatedAt().toString(),
                favoriteIdsCache != null && favoriteIdsCache.contains(v.getId()), missing);
    }

    // ── public API ──────────────────────────────────────────────────────────

    /** READ-ONLY scan. Never modifies files or DB. */
    public synchronized DedupPreview preview() {
        prepareItemCaches();
        Map<String, Group> plan = buildPlan();
        List<DedupGroup> groups = new ArrayList<>();
        int removable = 0;
        long reclaim = 0;

        for (Map.Entry<String, Group> e : plan.entrySet()) {
            Group g = e.getValue();
            // Only verified groups are actionable.
            List<DedupItem> removeItems = new ArrayList<>();
            long groupBytes = 0;
            if (g.verified) {
                for (Video v : g.removeList) {
                    removeItems.add(toItem(v));
                    groupBytes += v.getSize() == null ? 0 : v.getSize();
                }
                removable += removeItems.size();
                reclaim += groupBytes;
            } else {
                // unverified group: show nothing removable, just the flagged keeper note
                for (Video v : g.removeList) removeItems.add(toItem(v));
            }
            Video keep = g.keepList.get(0);
            groups.add(new DedupGroup(
                    g.key,
                    keep.getTitle() + " · " + humanSize(keep.getSize()) + " · " + humanDur(keep.getDuration()),
                    toItem(keep),
                    removeItems,
                    g.verified ? groupBytes : 0,
                    g.verified));
        }

        groups.sort((a, b) -> Long.compare(b.getReclaimBytes(), a.getReclaimBytes()));

        TrashInfo trash = trashInfo();
        return new DedupPreview(
                (int) videoRepository.count(),
                groups.size(),
                removable,
                reclaim,
                groups,
                trash.getPath(),
                trash.getFileCount(),
                trash.getBytes(),
                smbVideoScanService.isSmbConfigured());
    }

    /**
     * Execute cleanup for the given IDs. The plan is recomputed from scratch;
     * only IDs that are STILL valid non-keeper duplicates are touched.
     */
    public ApplyResult apply(List<Long> requestedIds) {
        Map<String, Group> plan = buildPlan();
        Map<Long, Long> removeToKeep = new HashMap<>();
        for (Group g : plan.values()) {
            if (!g.verified || g.keepList.isEmpty()) continue;
            Long keepId = g.keepList.get(0).getId();
            for (Video v : g.removeList) {
                if (v.getId() != null) removeToKeep.put(v.getId(), keepId);
            }
        }

        Path trashDir = Paths.get(videoDir, TRASH_FOLDER,
                LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss")));

        int removed = 0, skipped = 0;
        long reclaimed = 0;
        for (Long id : requestedIds) {
            Long keepId = removeToKeep.get(id);
            if (keepId == null) {
                skipped++;
                continue;
            }
            Video video = videoRepository.findById(id).orElse(null);
            if (video == null) {
                skipped++;
                continue;
            }
            long bytes = video.getSize() == null ? 0 : video.getSize();
            try {
                moveToTrash(video, trashDir);
                transferUserData(id, keepId);
                deleteAuxFiles(id);
                favoriteRepository.findByVideoId(id).ifPresent(favoriteRepository::delete);
                historyRepository.findByVideoId(id).ifPresent(historyRepository::delete);
                videoRepository.delete(video);
                removed++;
                reclaimed += bytes;
                log.info("Dedup removed id={} path={} (kept id={})", id, video.getPath(), keepId);
            } catch (Exception e) {
                log.error("Dedup failed for id={}: {}", id, e.getMessage(), e);
                skipped++;
            }
        }
        if (removed == 0) {
            // avoid leaving an empty timestamp folder
            try { Files.deleteIfExists(trashDir); } catch (Exception ignored) {}
        }
        return new ApplyResult(removed, reclaimed, skipped, trashDir.toString());
    }

    private void moveToTrash(Video video, Path trashDir) throws Exception {
        if (smbVideoScanService.isSmbPath(video.getPath())) return; // remote file: only clear DB record
        Path file = Paths.get(video.getPath()).toRealPath();
        Path root = Paths.get(videoDir).toRealPath();
        if (!file.startsWith(root)) {
            throw new IllegalStateException("Refusing to move file outside video directory: " + video.getPath());
        }
        Files.createDirectories(trashDir);
        Path target = trashDir.resolve(video.getId() + "__" + file.getFileName());
        try {
            Files.move(file, target, StandardCopyOption.REPLACE_EXISTING);
        } catch (java.nio.file.AtomicMoveNotSupportedException e) {
            Files.move(file, target, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    /** Keep the user's favorite and furthest watch progress on the kept copy. */
    private void transferUserData(Long removeId, Long keepId) {
        if (removeId.equals(keepId)) return;
        if (favoriteRepository.existsByVideoId(removeId) && !favoriteRepository.existsByVideoId(keepId)) {
            Favorite f = favoriteRepository.findByVideoId(removeId).orElse(null);
            if (f != null) {
                Favorite nf = new Favorite();
                nf.setVideoId(keepId);
                nf.setCreatedAt(f.getCreatedAt());
                favoriteRepository.save(nf);
            }
        }
        long removeProgress = progressOf(removeId);
        if (removeProgress > progressOf(keepId)) {
            PlayHistory h = historyRepository.findByVideoId(keepId).orElseGet(() -> {
                PlayHistory nh = new PlayHistory();
                nh.setVideoId(keepId);
                return nh;
            });
            h.setProgress(removeProgress);
            h.setUpdatedAt(LocalDateTime.now());
            historyRepository.save(h);
        }
    }

    private void deleteAuxFiles(Long id) {
        try { Files.deleteIfExists(Paths.get(coverDir, id + ".jpg")); }
        catch (Exception e) { log.warn("Could not delete cover for {}: {}", id, e.getMessage()); }
        try {
            Path hls = Paths.get(hlsDir, id.toString());
            if (Files.exists(hls)) {
                try (Stream<Path> walk = Files.walk(hls)) {
                    walk.sorted(Comparator.reverseOrder()).forEach(p -> {
                        try { Files.deleteIfExists(p); } catch (Exception ignored) {}
                    });
                }
            }
        } catch (Exception e) { log.warn("Could not delete HLS cache for {}: {}", id, e.getMessage()); }
    }

    /** Permanently delete everything in the recycle folder. Explicit user action only. */
    public TrashInfo emptyTrash() {
        Path trashDir = Paths.get(videoDir, TRASH_FOLDER);
        long count = 0, bytes = 0;
        if (Files.exists(trashDir)) {
            try (Stream<Path> walk = Files.walk(trashDir)) {
                List<Path> files = walk.filter(Files::isRegularFile).toList();
                for (Path p : files) {
                    try {
                        bytes += Files.size(p);
                        Files.deleteIfExists(p);
                        count++;
                    } catch (Exception ignored) {}
                }
            } catch (Exception e) {
                log.warn("Empty trash failed: {}", e.getMessage());
            }
            try (Stream<Path> walk = Files.walk(trashDir)) {
                walk.sorted(Comparator.reverseOrder()).forEach(p -> {
                    try { Files.deleteIfExists(p); } catch (Exception ignored) {}
                });
            } catch (Exception ignored) {}
        }
        return trashInfo();
    }

    public TrashInfo trashInfo() {
        Path trashDir = Paths.get(videoDir, TRASH_FOLDER);
        long count = 0, bytes = 0;
        if (Files.exists(trashDir)) {
            try (Stream<Path> walk = Files.walk(trashDir)) {
                List<Path> files = walk.filter(Files::isRegularFile).toList();
                for (Path p : files) {
                    try { bytes += Files.size(p); count++; } catch (Exception ignored) {}
                }
            } catch (Exception ignored) {}
        }
        return new TrashInfo(count, bytes, trashDir.toString());
    }

    private static String humanSize(Long bytes) {
        if (bytes == null) return "未知";
        double b = bytes;
        if (b < 1024) return (long) b + " B";
        if (b < 1024 * 1024) return String.format("%.1f KB", b / 1024);
        if (b < 1024L * 1024 * 1024) return String.format("%.1f MB", b / 1024 / 1024);
        return String.format("%.2f GB", b / 1024 / 1024 / 1024);
    }

    private static String humanDur(Long seconds) {
        if (seconds == null) return "未知";
        long m = seconds / 60, s = seconds % 60;
        return m + ":" + String.format("%02d", s);
    }
}
