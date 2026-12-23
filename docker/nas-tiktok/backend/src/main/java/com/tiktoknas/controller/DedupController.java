package com.tiktoknas.controller;

import com.tiktoknas.service.DedupService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

@RestController
@RequestMapping("/api/dedup")
@RequiredArgsConstructor
public class DedupController {

    private final DedupService dedupService;

    /** Read-only preview of duplicate groups. */
    @GetMapping("/preview")
    public DedupService.DedupPreview preview() {
        return dedupService.preview();
    }

    /** Execute cleanup for explicitly requested IDs (re-validated server-side). */
    @PostMapping("/apply")
    public ResponseEntity<DedupService.ApplyResult> apply(@RequestBody Map<String, Object> body) {
        Object raw = body.get("ids");
        if (!(raw instanceof List<?> list)) {
            return ResponseEntity.badRequest().build();
        }
        List<Long> ids = list.stream()
                .filter(n -> n instanceof Number)
                .map(n -> ((Number) n).longValue())
                .toList();
        if (ids.isEmpty()) {
            return ResponseEntity.badRequest().build();
        }
        return ResponseEntity.ok(dedupService.apply(ids));
    }

    /** Current recycle-bin contents. */
    @GetMapping("/trash")
    public DedupService.TrashInfo trash() {
        return dedupService.trashInfo();
    }

    /** Permanently empty the recycle bin (explicit action). */
    @PostMapping("/trash/empty")
    public DedupService.TrashInfo emptyTrash() {
        return dedupService.emptyTrash();
    }
}
