;; diff-speed entry core v2 (own code, written in-session).
;; One WASM call per case: scan escaped JSON string bytes, intern lines,
;; anchor-segmented exact Myers (makefun-diff tie-break), format the patch.
(module
  (memory (export "memory") 1024 1024)

  (global $OUT i32 (i32.const 16777216))
  (global $OLD_STARTS i32 (i32.const 20971520))
  (global $OLD_LENS i32 (i32.const 21233664))
  (global $NEW_STARTS i32 (i32.const 21495808))
  (global $NEW_LENS i32 (i32.const 21757952))
  (global $OLD_IDS i32 (i32.const 22020096))
  (global $NEW_IDS i32 (i32.const 22282240))
  (global $HT i32 (i32.const 22544384))
  (global $HT_MASK i32 (i32.const 131071))
  (global $FREQ_A i32 (i32.const 24641536))
  (global $FREQ_B i32 (i32.const 25165824))
  (global $MARK i32 (i32.const 25690112))
  (global $POSB i32 (i32.const 26214400))
  (global $CAND_I i32 (i32.const 26738688))
  (global $CAND_J i32 (i32.const 27000832))
  (global $TAILS i32 (i32.const 27262976))
  (global $PREV i32 (i32.const 27525120))
  (global $ANCH_I i32 (i32.const 27787264))
  (global $ANCH_J i32 (i32.const 28049408))
  (global $KEPT_I i32 (i32.const 28311552))
  (global $KEPT_J i32 (i32.const 28573696))
  (global $RUNS i32 (i32.const 28835840))
  (global $RTMP i32 (i32.const 29884416))
  (global $VSCRATCH i32 (i32.const 30408704))
  (global $VSCRATCH_N i32 (i32.const 4194304))
  (global $CHANGES i32 (i32.const 47185920))
  (global $HUNKS i32 (i32.const 48234496))
  (global $ITOA_BUF i32 (i32.const 48496640))
  (global $SEGD i32 (i32.const 48600000))
  (global $RTMP2 i32 (i32.const 49000000))

  (global $next_id (mut i32) (i32.const 0))
  (global $mark_gen (mut i32) (i32.const 0))

  ;; ---- hashing: FNV-1a over 4-byte words + tail bytes ----
  (func $hash (param $ptr i32) (param $len i32) (result i32)
    (local $h i32) (local $i i32) (local $end i32) (local $wend i32)
    (local.set $h (i32.const 2166136261))
    (local.set $end (i32.add (local.get $ptr) (local.get $len)))
    (local.set $wend (i32.sub (local.get $end) (i32.rem_u (local.get $len) (i32.const 4))))
    (local.set $i (local.get $ptr))
    (block $donew
      (loop $loopw
        (br_if $donew (i32.ge_u (local.get $i) (local.get $wend)))
        (local.set $h (i32.xor (local.get $h) (i32.load (local.get $i))))
        (local.set $h (i32.mul (local.get $h) (i32.const 16777619)))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $loopw)))
    (block $donet
      (loop $loopt
        (br_if $donet (i32.ge_u (local.get $i) (local.get $end)))
        (local.set $h (i32.xor (local.get $h) (i32.load8_u (local.get $i))))
        (local.set $h (i32.mul (local.get $h) (i32.const 16777619)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loopt)))
    (local.get $h))

  (func $bytes_eq (param $p1 i32) (param $l1 i32) (param $p2 i32) (param $l2 i32) (result i32)
    (local $i i32)
    (if (i32.ne (local.get $l1) (local.get $l2)) (then (return (i32.const 0))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $l1)))
        (if (i32.ne (i32.load8_u (i32.add (local.get $p1) (local.get $i)))
                    (i32.load8_u (i32.add (local.get $p2) (local.get $i))))
          (then (return (i32.const 0))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)))
    (i32.const 1))

  (func $intern (param $ptr i32) (param $len i32) (result i32)
    (local $h i32) (local $idx i32) (local $e i32) (local $eh i32)
    (local.set $h (call $hash (local.get $ptr) (local.get $len)))
    (if (i32.eqz (local.get $h)) (then (local.set $h (i32.const 1))))
    (local.set $idx (i32.and (local.get $h) (global.get $HT_MASK)))
    (loop $probe
      (local.set $e (i32.add (global.get $HT) (i32.mul (local.get $idx) (i32.const 16))))
      (local.set $eh (i32.load (local.get $e)))
      (if (i32.eqz (local.get $eh))
        (then
          (i32.store (local.get $e) (local.get $h))
          (i32.store (i32.add (local.get $e) (i32.const 4)) (local.get $ptr))
          (i32.store (i32.add (local.get $e) (i32.const 8)) (local.get $len))
          (i32.store (i32.add (local.get $e) (i32.const 12)) (global.get $next_id))
          (global.set $next_id (i32.add (global.get $next_id) (i32.const 1)))
          (return (i32.load (i32.add (local.get $e) (i32.const 12))))))
      (if (i32.and
            (i32.eq (local.get $eh) (local.get $h))
            (call $bytes_eq (local.get $ptr) (local.get $len)
              (i32.load (i32.add (local.get $e) (i32.const 4)))
              (i32.load (i32.add (local.get $e) (i32.const 8)))))
        (then (return (i32.load (i32.add (local.get $e) (i32.const 12))))))
      (local.set $idx (i32.and (i32.add (local.get $idx) (i32.const 1)) (global.get $HT_MASK)))
      (br $probe))
    (unreachable))

  ;; hex digit value at ptr, or -1
  (func $hexval (param $p i32) (result i32)
    (local $b i32)
    (local.set $b (i32.load8_u (local.get $p)))
    (if (i32.and (i32.ge_u (local.get $b) (i32.const 48)) (i32.le_u (local.get $b) (i32.const 57)))
      (then (return (i32.sub (local.get $b) (i32.const 48)))))
    (if (i32.and (i32.ge_u (local.get $b) (i32.const 97)) (i32.le_u (local.get $b) (i32.const 102)))
      (then (return (i32.add (i32.sub (local.get $b) (i32.const 97)) (i32.const 10)))))
    (if (i32.and (i32.ge_u (local.get $b) (i32.const 65)) (i32.le_u (local.get $b) (i32.const 70)))
      (then (return (i32.add (i32.sub (local.get $b) (i32.const 65)) (i32.const 10)))))
    (i32.const -1))

  ;; \uXXXX code point at ptr (ptr points at 'u'), or -1
  (func $hex4 (param $p i32) (result i32)
    (local $v i32) (local $d i32) (local $i i32)
    (local.set $v (i32.const 0))
    (local.set $i (i32.const 0))
    (block $bad
      (loop $loop
        (br_if $bad (i32.ge_u (local.get $i) (i32.const 4)))
        (local.set $d (call $hexval (i32.add (local.get $p) (i32.add (i32.const 1) (local.get $i)))))
        (if (i32.lt_s (local.get $d) (i32.const 0)) (then (return (i32.const -1))))
        (local.set $v (i32.or (i32.shl (local.get $v) (i32.const 4)) (local.get $d)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)))
    (local.get $v))

  ;; Scan escaped JSON string bytes into lines. Returns line count.
  ;; A line ends after the 2-byte sequence backslash-'n' (included), or at the
  ;; end of the range (bare last line). A \u000a escape also ends a line.
  (func $scan_lines (param $tptr i32) (param $tlen i32) (param $starts i32) (param $lens i32) (result i32)
    (local $i i32) (local $start i32) (local $count i32) (local $b i32) (local $nb i32) (local $cp i32)
    (local.set $i (i32.const 0))
    (local.set $start (i32.const 0))
    (local.set $count (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $tlen)))
        (local.set $b (i32.load8_u (i32.add (local.get $tptr) (local.get $i))))
        (if (i32.eq (local.get $b) (i32.const 92))
          (then
            (if (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $tlen))
              (then (local.set $i (local.get $tlen)) (br $loop)))
            (local.set $nb (i32.load8_u (i32.add (local.get $tptr) (i32.add (local.get $i) (i32.const 1)))))
            (if (i32.eq (local.get $nb) (i32.const 110))
              (then
                (i32.store (i32.add (local.get $starts) (i32.mul (local.get $count) (i32.const 4)))
                  (i32.add (local.get $tptr) (local.get $start)))
                (i32.store (i32.add (local.get $lens) (i32.mul (local.get $count) (i32.const 4)))
                  (i32.sub (i32.add (local.get $i) (i32.const 2)) (local.get $start)))
                (local.set $count (i32.add (local.get $count) (i32.const 1)))
                (local.set $i (i32.add (local.get $i) (i32.const 2)))
                (local.set $start (local.get $i)))
              (else
                (if (i32.eq (local.get $nb) (i32.const 117))
                  (then
                    (local.set $cp (call $hex4 (i32.add (local.get $tptr) (i32.add (local.get $i) (i32.const 1)))))
                    (if (i32.eq (local.get $cp) (i32.const 10))
                      (then
                        (i32.store (i32.add (local.get $starts) (i32.mul (local.get $count) (i32.const 4)))
                          (i32.add (local.get $tptr) (local.get $start)))
                        (i32.store (i32.add (local.get $lens) (i32.mul (local.get $count) (i32.const 4)))
                          (i32.sub (i32.add (local.get $i) (i32.const 6)) (local.get $start)))
                        (local.set $count (i32.add (local.get $count) (i32.const 1)))
                        (local.set $i (i32.add (local.get $i) (i32.const 6)))
                        (local.set $start (local.get $i)))
                      (else (local.set $i (i32.add (local.get $i) (i32.const 6))))))
                  (else (local.set $i (i32.add (local.get $i) (i32.const 2)))))))
            (br $loop)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)))
    (if (i32.lt_u (local.get $start) (local.get $tlen))
      (then
        (i32.store (i32.add (local.get $starts) (i32.mul (local.get $count) (i32.const 4)))
          (i32.add (local.get $tptr) (local.get $start)))
        (i32.store (i32.add (local.get $lens) (i32.mul (local.get $count) (i32.const 4)))
          (i32.sub (local.get $tlen) (local.get $start)))
        (local.set $count (i32.add (local.get $count) (i32.const 1)))))
    (local.get $count))

  ;; ---- Myers on one segment (id arrays) ----
  ;; Writes runs (kind,count) pairs to runsPtr, returns run count, or -1.
  ;; kind: 0 keep, 1 del, 2 ins.
  (func $myers_seg (param $ap i32) (param $n i32) (param $bp i32) (param $m i32) (param $runs i32) (result i32)
    (local $D i32) (local $d i32) (local $k i32) (local $x i32) (local $y i32)
    (local $delX i32) (local $insX i32) (local $vbase i32) (local $vpbase i32)
    (local $xEnd i32) (local $xPre i32) (local $isDel i32) (local $keep i32)
    (local $rc i32) (local $w i32) (local $a i32) (local $b i32)
    ;; degenerate cases
    (if (i32.eqz (local.get $n))
      (then
        (if (i32.eqz (local.get $m)) (then (return (i32.const 0))))
        (i32.store (local.get $runs) (i32.const 2))
        (i32.store (i32.add (local.get $runs) (i32.const 4)) (local.get $m))
        (return (i32.const 1))))
    (if (i32.eqz (local.get $m))
      (then
        (i32.store (local.get $runs) (i32.const 1))
        (i32.store (i32.add (local.get $runs) (i32.const 4)) (local.get $n))
        (return (i32.const 1))))
    ;; d = 0
    (local.set $x (i32.const 0))
    (block $s0
      (loop $l0
        (br_if $s0 (i32.or (i32.ge_u (local.get $x) (local.get $n)) (i32.ge_u (local.get $x) (local.get $m))))
        (br_if $s0 (i32.ne (i32.load (i32.add (local.get $ap) (i32.mul (local.get $x) (i32.const 4))))
                           (i32.load (i32.add (local.get $bp) (i32.mul (local.get $x) (i32.const 4))))))
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br $l0)))
    (i32.store (global.get $VSCRATCH) (local.get $x))
    (if (i32.and (i32.eq (local.get $x) (local.get $n)) (i32.eq (local.get $x) (local.get $m)))
      (then (local.set $D (i32.const 0)))
      (else
        (local.set $D (i32.const -1))
        (local.set $d (i32.const 1))
        (block $outer
          (loop $dl
            ;; capacity: need (d+1)^2 entries
            (if (i32.gt_u (i32.mul (i32.add (local.get $d) (i32.const 1)) (i32.add (local.get $d) (i32.const 1)))
                          (global.get $VSCRATCH_N))
              (then (return (i32.const -1))))
            (local.set $vbase (i32.mul (local.get $d) (local.get $d)))
            (local.set $vpbase (i32.mul (i32.sub (local.get $d) (i32.const 1)) (i32.sub (local.get $d) (i32.const 1))))
            ;; fill vd with -1
            (memory.fill (i32.add (global.get $VSCRATCH) (i32.mul (local.get $vbase) (i32.const 4)))
                         (i32.const 255) (i32.mul (i32.add (i32.mul (local.get $d) (i32.const 2)) (i32.const 1)) (i32.const 4)))
            (local.set $k (i32.sub (i32.const 0) (local.get $d)))
            (block $kdone
              (loop $kl
                ;; delX
                (local.set $delX (i32.const -1))
                (if (i32.and (i32.ge_s (i32.sub (local.get $k) (i32.const 1)) (i32.sub (i32.const 0) (i32.sub (local.get $d) (i32.const 1))))
                             (i32.le_s (i32.sub (local.get $k) (i32.const 1)) (i32.sub (local.get $d) (i32.const 1))))
                  (then (local.set $delX (i32.load (i32.add (global.get $VSCRATCH)
                    (i32.mul (i32.add (local.get $vpbase) (i32.add (local.get $k) (i32.sub (local.get $d) (i32.const 2)))) (i32.const 4)))))))
                ;; insX
                (local.set $insX (i32.const -1))
                (if (i32.and (i32.ge_s (i32.add (local.get $k) (i32.const 1)) (i32.sub (i32.const 0) (i32.sub (local.get $d) (i32.const 1))))
                             (i32.le_s (i32.add (local.get $k) (i32.const 1)) (i32.sub (local.get $d) (i32.const 1))))
                  (then (local.set $insX (i32.load (i32.add (global.get $VSCRATCH)
                    (i32.mul (i32.add (local.get $vpbase) (i32.add (local.get $k) (local.get $d))) (i32.const 4)))))))
                ;; validity + choice
                (if (i32.and
                      (i32.and (i32.ge_s (local.get $delX) (i32.const 0)) (i32.lt_u (local.get $delX) (local.get $n)))
                      (i32.or
                        (i32.eqz (i32.and (i32.ge_s (local.get $insX) (i32.const 0)) (i32.le_u (i32.sub (local.get $insX) (local.get $k)) (local.get $m))))
                        (i32.ge_s (i32.add (local.get $delX) (i32.const 1)) (local.get $insX))))
                  (then (local.set $x (i32.add (local.get $delX) (i32.const 1))))
                  (else
                    (if (i32.and (i32.ge_s (local.get $insX) (i32.const 0)) (i32.le_u (i32.sub (local.get $insX) (local.get $k)) (local.get $m)))
                      (then (local.set $x (local.get $insX)))
                      (else
                        ;; neither valid: leave -1, next k
                        (local.set $k (i32.add (local.get $k) (i32.const 2)))
                        (br_if $kdone (i32.gt_s (local.get $k) (local.get $d)))
                        (br $kl)))))
                (local.set $y (i32.sub (local.get $x) (local.get $k)))
                (block $sn
                  (loop $sl
                    (br_if $sn (i32.or (i32.ge_u (local.get $x) (local.get $n)) (i32.ge_u (local.get $y) (local.get $m))))
                    (br_if $sn (i32.ne (i32.load (i32.add (local.get $ap) (i32.mul (local.get $x) (i32.const 4))))
                                       (i32.load (i32.add (local.get $bp) (i32.mul (local.get $y) (i32.const 4))))))
                    (local.set $x (i32.add (local.get $x) (i32.const 1)))
                    (local.set $y (i32.add (local.get $y) (i32.const 1)))
                    (br $sl)))
                (i32.store (i32.add (global.get $VSCRATCH) (i32.mul (i32.add (local.get $vbase) (i32.add (local.get $k) (local.get $d))) (i32.const 4))) (local.get $x))
                (if (i32.and (i32.eq (local.get $x) (local.get $n)) (i32.eq (local.get $y) (local.get $m)))
                  (then (local.set $D (local.get $d)) (br $outer)))
                (local.set $k (i32.add (local.get $k) (i32.const 2)))
                (br_if $kdone (i32.gt_s (local.get $k) (local.get $d)))
                (br $kl)))
            (local.set $d (i32.add (local.get $d) (i32.const 1)))
            (br $dl)))
        (if (i32.lt_s (local.get $D) (i32.const 0)) (then (return (i32.const -1))))))
    ;; ---- backtrack into RTMP (reversed), then reverse+merge into runs ----
    (local.set $k (i32.sub (local.get $n) (local.get $m)))
    (local.set $xEnd (i32.load (i32.add (global.get $VSCRATCH)
      (i32.mul (i32.add (i32.mul (local.get $D) (local.get $D)) (i32.add (local.get $k) (local.get $D))) (i32.const 4)))))
    (local.set $rc (i32.const 0))
    (local.set $d (local.get $D))
    (block $bdone
      (loop $bl
        (br_if $bdone (i32.eqz (local.get $d)))
        (local.set $vpbase (i32.mul (i32.sub (local.get $d) (i32.const 1)) (i32.sub (local.get $d) (i32.const 1))))
        (local.set $delX (i32.const -1))
        (if (i32.and (i32.ge_s (i32.sub (local.get $k) (i32.const 1)) (i32.sub (i32.const 0) (i32.sub (local.get $d) (i32.const 1))))
                     (i32.le_s (i32.sub (local.get $k) (i32.const 1)) (i32.sub (local.get $d) (i32.const 1))))
          (then (local.set $delX (i32.load (i32.add (global.get $VSCRATCH)
            (i32.mul (i32.add (local.get $vpbase) (i32.add (local.get $k) (i32.sub (local.get $d) (i32.const 2)))) (i32.const 4)))))))
        (local.set $insX (i32.const -1))
        (if (i32.and (i32.ge_s (i32.add (local.get $k) (i32.const 1)) (i32.sub (i32.const 0) (i32.sub (local.get $d) (i32.const 1))))
                     (i32.le_s (i32.add (local.get $k) (i32.const 1)) (i32.sub (local.get $d) (i32.const 1))))
          (then (local.set $insX (i32.load (i32.add (global.get $VSCRATCH)
            (i32.mul (i32.add (local.get $vpbase) (i32.add (local.get $k) (local.get $d))) (i32.const 4)))))))
        (if (i32.and
              (i32.and (i32.ge_s (local.get $delX) (i32.const 0)) (i32.lt_u (local.get $delX) (local.get $n)))
              (i32.or
                (i32.eqz (i32.and (i32.ge_s (local.get $insX) (i32.const 0)) (i32.le_u (i32.sub (local.get $insX) (local.get $k)) (local.get $m))))
                (i32.ge_s (i32.add (local.get $delX) (i32.const 1)) (local.get $insX))))
          (then (local.set $isDel (i32.const 1)) (local.set $xPre (i32.add (local.get $delX) (i32.const 1))))
          (else (local.set $isDel (i32.const 0)) (local.set $xPre (local.get $insX))))
        (local.set $keep (i32.sub (local.get $xEnd) (local.get $xPre)))
        (if (i32.gt_s (local.get $keep) (i32.const 0))
          (then
            (i32.store (i32.add (global.get $RTMP) (i32.mul (local.get $rc) (i32.const 8))) (i32.const 0))
            (i32.store (i32.add (global.get $RTMP) (i32.add (i32.mul (local.get $rc) (i32.const 8)) (i32.const 4))) (local.get $keep))
            (local.set $rc (i32.add (local.get $rc) (i32.const 1)))))
        (i32.store (i32.add (global.get $RTMP) (i32.mul (local.get $rc) (i32.const 8)))
          (if (result i32) (local.get $isDel) (then (i32.const 1)) (else (i32.const 2))))
        (i32.store (i32.add (global.get $RTMP) (i32.add (i32.mul (local.get $rc) (i32.const 8)) (i32.const 4))) (i32.const 1))
        (local.set $rc (i32.add (local.get $rc) (i32.const 1)))
        (local.set $xEnd (if (result i32) (local.get $isDel) (then (local.get $delX)) (else (local.get $insX))))
        (local.set $k (if (result i32) (local.get $isDel) (then (i32.sub (local.get $k) (i32.const 1))) (else (i32.add (local.get $k) (i32.const 1)))))
        (local.set $d (i32.sub (local.get $d) (i32.const 1)))
        (br $bl)))
    (if (i32.gt_s (local.get $xEnd) (i32.const 0))
      (then
        (i32.store (i32.add (global.get $RTMP) (i32.mul (local.get $rc) (i32.const 8))) (i32.const 0))
        (i32.store (i32.add (global.get $RTMP) (i32.add (i32.mul (local.get $rc) (i32.const 8)) (i32.const 4))) (local.get $xEnd))
        (local.set $rc (i32.add (local.get $rc) (i32.const 1)))))
    ;; reverse RTMP[0..rc) into runs, merging adjacent same-kind
    (local.set $w (i32.const 0))
    (local.set $a (i32.sub (local.get $rc) (i32.const 1)))
    (block $rdone
      (loop $rl
        (br_if $rdone (i32.lt_s (local.get $a) (i32.const 0)))
        (local.set $b (i32.load (i32.add (global.get $RTMP) (i32.mul (local.get $a) (i32.const 8)))))
        (if (i32.and (i32.gt_s (local.get $w) (i32.const 0))
                     (i32.eq (i32.load (i32.add (local.get $runs) (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)))) (local.get $b)))
          (then
            (i32.store (i32.add (local.get $runs) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4)))
              (i32.add (i32.load (i32.add (local.get $runs) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4))))
                       (i32.load (i32.add (global.get $RTMP) (i32.add (i32.mul (local.get $a) (i32.const 8)) (i32.const 4)))))))
          (else
            (i32.store (i32.add (local.get $runs) (i32.mul (local.get $w) (i32.const 8))) (local.get $b))
            (i32.store (i32.add (local.get $runs) (i32.add (i32.mul (local.get $w) (i32.const 8)) (i32.const 4)))
              (i32.load (i32.add (global.get $RTMP) (i32.add (i32.mul (local.get $a) (i32.const 8)) (i32.const 4)))))
            (local.set $w (i32.add (local.get $w) (i32.const 1)))))
        (local.set $a (i32.sub (local.get $a) (i32.const 1)))
        (br $rl)))
    (local.get $w))

  ;; ---- LIS on candJ[0..count): writes LIS candidate indices (in order) ----
  ;; into TAILS-reconstructed list at $ANCH_J side? We write indices to $PREV area reuse:
  ;; returns lis length; indices are written to $TAILS (as candidate indices, in order).
  (func $lis (param $cj i32) (param $count i32) (result i32)
    (local $i i32) (local $lo i32) (local $hi i32) (local $mid i32) (local $tlen i32) (local $cur i32) (local $out i32)
    (local.set $tlen (i32.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $lo (i32.const 0))
        (local.set $hi (local.get $tlen))
        (block $bs
          (loop $bl
            (br_if $bs (i32.ge_u (local.get $lo) (local.get $hi)))
            (local.set $mid (i32.shr_u (i32.add (local.get $lo) (local.get $hi)) (i32.const 1)))
            (if (i32.lt_s (i32.load (i32.add (local.get $cj) (i32.mul (i32.load (i32.add (global.get $TAILS) (i32.mul (local.get $mid) (i32.const 4)))) (i32.const 4))))
                          (i32.load (i32.add (local.get $cj) (i32.mul (local.get $i) (i32.const 4)))))
              (then (local.set $lo (i32.add (local.get $mid) (i32.const 1))))
              (else (local.set $hi (local.get $mid))))
            (br $bl)))
        (if (i32.gt_u (local.get $lo) (i32.const 0))
          (then (i32.store (i32.add (global.get $PREV) (i32.mul (local.get $i) (i32.const 4)))
                  (i32.load (i32.add (global.get $TAILS) (i32.mul (i32.sub (local.get $lo) (i32.const 1)) (i32.const 4))))))
          (else (i32.store (i32.add (global.get $PREV) (i32.mul (local.get $i) (i32.const 4))) (i32.const -1))))
        (if (i32.eq (local.get $lo) (local.get $tlen))
          (then
            (i32.store (i32.add (global.get $TAILS) (i32.mul (local.get $tlen) (i32.const 4))) (local.get $i))
            (local.set $tlen (i32.add (local.get $tlen) (i32.const 1))))
          (else (i32.store (i32.add (global.get $TAILS) (i32.mul (local.get $lo) (i32.const 4))) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)))
    ;; reconstruct into $ANCH_I/J? No: write indices to $TAILS region end? Use $KEPT_I as temp out (will be overwritten later).
    (local.set $out (local.get $tlen))
    (local.set $cur (if (result i32) (i32.gt_u (local.get $tlen) (i32.const 0))
      (then (i32.load (i32.add (global.get $TAILS) (i32.mul (i32.sub (local.get $tlen) (i32.const 1)) (i32.const 4)))))
      (else (i32.const -1))))
    (block $rdone
      (loop $rl
        (br_if $rdone (i32.lt_s (local.get $cur) (i32.const 0)))
        (local.set $out (i32.sub (local.get $out) (i32.const 1)))
        (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $out) (i32.const 4))) (local.get $cur))
        (local.set $cur (i32.load (i32.add (global.get $PREV) (i32.mul (local.get $cur) (i32.const 4)))))
        (br $rl)))
    (local.get $tlen))

  ;; ---- write helpers ----
  ;; itoa: write decimal val (val >= 0) at out, return new out
  (func $itoa (param $out i32) (param $val i32) (result i32)
    (local $n i32) (local $i i32) (local $d i32) (local $j i32)
    (local.set $n (local.get $val))
    (local.set $i (i32.const 0))
    (if (i32.eqz (local.get $n))
      (then (i32.store8 (local.get $out) (i32.const 48)) (return (i32.add (local.get $out) (i32.const 1)))))
    (block $done
      (loop $loop
        (br_if $done (i32.eqz (local.get $n)))
        (i32.store8 (i32.add (global.get $ITOA_BUF) (local.get $i))
          (i32.add (i32.rem_u (local.get $n) (i32.const 10)) (i32.const 48)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (local.set $n (i32.div_u (local.get $n) (i32.const 10)))
        (br $loop)))
    (local.set $j (local.get $i))
    (block $done2
      (loop $loop2
        (br_if $done2 (i32.eqz (local.get $j)))
        (local.set $j (i32.sub (local.get $j) (i32.const 1)))
        (local.set $d (i32.load8_u (i32.add (global.get $ITOA_BUF) (local.get $j))))
        (i32.store8 (local.get $out) (local.get $d))
        (local.set $out (i32.add (local.get $out) (i32.const 1)))
        (br $loop2)))
    (local.get $out))

  ;; copy a literal string (ptr,len) to out; returns new out
  (func $lit (param $out i32) (param $ptr i32) (param $len i32) (result i32)
    (memory.copy (local.get $out) (local.get $ptr) (local.get $len))
    (i32.add (local.get $out) (local.get $len)))

  ;; UTF-8 encode cp at out; returns new out
  (func $utf8 (param $out i32) (param $cp i32) (result i32)
    (if (i32.lt_u (local.get $cp) (i32.const 128))
      (then (i32.store8 (local.get $out) (local.get $cp)) (return (i32.add (local.get $out) (i32.const 1)))))
    (if (i32.lt_u (local.get $cp) (i32.const 2048))
      (then
        (i32.store8 (local.get $out) (i32.or (i32.const 192) (i32.shr_u (local.get $cp) (i32.const 6))))
        (i32.store8 (i32.add (local.get $out) (i32.const 1)) (i32.or (i32.const 128) (i32.and (local.get $cp) (i32.const 63))))
        (return (i32.add (local.get $out) (i32.const 2)))))
    (if (i32.lt_u (local.get $cp) (i32.const 65536))
      (then
        (i32.store8 (local.get $out) (i32.or (i32.const 224) (i32.shr_u (local.get $cp) (i32.const 12))))
        (i32.store8 (i32.add (local.get $out) (i32.const 1)) (i32.or (i32.const 128) (i32.and (i32.shr_u (local.get $cp) (i32.const 6)) (i32.const 63))))
        (i32.store8 (i32.add (local.get $out) (i32.const 2)) (i32.or (i32.const 128) (i32.and (local.get $cp) (i32.const 63))))
        (return (i32.add (local.get $out) (i32.const 3)))))
    (i32.store8 (local.get $out) (i32.or (i32.const 240) (i32.shr_u (local.get $cp) (i32.const 18))))
    (i32.store8 (i32.add (local.get $out) (i32.const 1)) (i32.or (i32.const 128) (i32.and (i32.shr_u (local.get $cp) (i32.const 12)) (i32.const 63))))
    (i32.store8 (i32.add (local.get $out) (i32.const 2)) (i32.or (i32.const 128) (i32.and (i32.shr_u (local.get $cp) (i32.const 6)) (i32.const 63))))
    (i32.store8 (i32.add (local.get $out) (i32.const 3)) (i32.or (i32.const 128) (i32.and (local.get $cp) (i32.const 63))))
    (i32.add (local.get $out) (i32.const 4)))

(func
  $hex4u
  (param $lp i32)
  (param $i i32)
  (result i32)
  (local $cp i32)
  (local $cp2 i32)
  (local $res i32)
  (local.set $cp (call $hex4 (i32.add (local.get $lp) (i32.add (local.get $i) (i32.const 1)))))
  (local.set $res (local.get $cp))
  (if
    (i32.ge_s (local.get $cp) (i32.const 0))
    (then
      (if
        (i32.and (i32.ge_u (local.get $cp) (i32.const 55296)) (i32.le_u (local.get $cp) (i32.const 56319)))
        (then
          (if
            (i32.and (i32.eq (i32.load8_u (i32.add (local.get $lp) (i32.add (local.get $i) (i32.const 6)))) (i32.const 92)) (i32.eq (i32.load8_u (i32.add (local.get $lp) (i32.add (local.get $i) (i32.const 7)))) (i32.const 117)))
            (then
              (local.set $cp2 (call $hex4 (i32.add (local.get $lp) (i32.add (local.get $i) (i32.const 7)))))
              (if
                (i32.and (i32.ge_u (local.get $cp2) (i32.const 56320)) (i32.le_u (local.get $cp2) (i32.const 57343)))
                (then
                  (local.set $res (i32.add (i32.const 65536) (i32.add (i32.shl (i32.sub (local.get $cp) (i32.const 55296)) (i32.const 10)) (i32.sub (local.get $cp2) (i32.const 56320)))))
                )
              )
            )
          )
        )
      )
    )
  )
  (local.get $res)
)

(func
  $wline
  (param $out i32)
  (param $op i32)
  (param $lp i32)
  (param $ll i32)
  (result i32)
  (local $i i32)
  (local $endsNL i32)
  (local $b i32)
  (local $nb i32)
  (local $cp i32)
  (i32.store8 (local.get $out) (local.get $op))
  (local.set $out (i32.add (local.get $out) (i32.const 1)))
  (local.set $i (i32.const 0))
  (local.set $endsNL (i32.const 0))
  (block
    $done
    (loop
      $loop
      (br_if $done (i32.ge_u (local.get $i) (local.get $ll)))
      (local.set $b (i32.load8_u (i32.add (local.get $lp) (local.get $i))))
      (if
        (i32.eq (local.get $b) (i32.const 92))
        (then
          (local.set $nb (i32.load8_u (i32.add (local.get $lp) (i32.add (local.get $i) (i32.const 1)))))
          (if
            (i32.eq (local.get $nb) (i32.const 110))
            (then
              (i32.store8 (local.get $out) (i32.const 10))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $endsNL (i32.const 1))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 114))
            (then
              (i32.store8 (local.get $out) (i32.const 13))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 92))
            (then
              (i32.store8 (local.get $out) (i32.const 92))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 34))
            (then
              (i32.store8 (local.get $out) (i32.const 34))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 47))
            (then
              (i32.store8 (local.get $out) (i32.const 47))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 98))
            (then
              (i32.store8 (local.get $out) (i32.const 8))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 102))
            (then
              (i32.store8 (local.get $out) (i32.const 12))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 116))
            (then
              (i32.store8 (local.get $out) (i32.const 9))
              (local.set $out (i32.add (local.get $out) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 2)))
            )
          )
          (if
            (i32.eq (local.get $nb) (i32.const 117))
            (then
              (local.set $cp (call $hex4u (local.get $lp) (local.get $i)))
              (if
                (i32.lt_s (local.get $cp) (i32.const 0))
                (then
                  (i32.store8 (local.get $out) (i32.const 92))
                  (local.set $out (i32.add (local.get $out) (i32.const 1)))
                  (local.set $i (i32.add (local.get $i) (i32.const 1)))
                )
                (else
                  (if
                    (i32.ge_u (local.get $cp) (i32.const 65536))
                    (then (local.set $i (i32.add (local.get $i) (i32.const 12))))
                    (else (local.set $i (i32.add (local.get $i) (i32.const 6))))
                  )
                  (if (i32.eq (local.get $cp) (i32.const 10)) (then (local.set $endsNL (i32.const 1))))
                  (local.set $out (call $utf8 (local.get $out) (local.get $cp)))
                )
              )
            )
          )
          (br $loop)
        )
        (else
          (i32.store8 (local.get $out) (local.get $b))
          (local.set $out (i32.add (local.get $out) (i32.const 1)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $loop)
        )
      )
    )
  )
  (if
    (i32.eqz (local.get $endsNL))
    (then
      (i32.store8 (local.get $out) (i32.const 10))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (i32.store8 (local.get $out) (i32.const 37))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (i32.store8 (local.get $out) (i32.const 10))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
    )
  )
  (local.get $out)
)
(func
  $format
  (param $runs i32)
  (param $rc i32)
  (param $n i32)
  (param $m i32)
  (param $out i32)
  (result i32)
  (local $start i32)
  (local $o i32)
  (local $p i32)
  (local $deleted i32)
  (local $inserted i32)
  (local $cc i32)
  (local $hc i32)
  (local $i i32)
  (local $kind i32)
  (local $cnt i32)
  (local $co i32)
  (local $cp i32)
  (local $cd i32)
  (local $ci i32)
  (local $oldStart i32)
  (local $newStart i32)
  (local $after i32)
  (local $oldEnd i32)
  (local $newEnd i32)
  (local $at i32)
  (local $h i32)
  (local $hs i32)
  (local $hn i32)
  (local $ci2 i32)
  (local $haveCh i32)
  (local $lastO i32)
  (local $lastP i32)
  (local $lastD i32)
  (local $lastI i32)
  (local $hunkHas i32)
  (local $hunkLast i32)
  (local.set $start (local.get $out))
  (local.set $o (i32.const 0))
  (local.set $p (i32.const 0))
  (local.set $deleted (i32.const 0))
  (local.set $inserted (i32.const 0))
  (local.set $cc (i32.const 0))
  (local.set $hc (i32.const 0))
  (local.set $i (i32.const 0))
  (local.set $haveCh (i32.const 0))
  (local.set $lastO (i32.const 0))
  (local.set $lastP (i32.const 0))
  (local.set $lastD (i32.const 0))
  (local.set $lastI (i32.const 0))
  (local.set $hunkHas (i32.const 0))
  (local.set $hunkLast (i32.const 0))
  (block
    $done
    (loop
      $loop
      (br_if $done (i32.ge_u (local.get $i) (local.get $rc)))
      (local.set $kind (i32.load (i32.add (local.get $runs) (i32.mul (local.get $i) (i32.const 8)))))
      (local.set $cnt (i32.load (i32.add (local.get $runs) (i32.add (i32.mul (local.get $i) (i32.const 8)) (i32.const 4)))))
      (if
        (i32.eqz (local.get $kind))
        (then
          (local.set $o (i32.add (local.get $o) (local.get $cnt)))
          (local.set $p (i32.add (local.get $p) (local.get $cnt)))
        )
        (else
          (if
            (i32.or (i32.eqz (local.get $haveCh)) (i32.or (i32.ne (i32.add (local.get $lastO) (local.get $lastD)) (local.get $o)) (i32.ne (i32.add (local.get $lastP) (local.get $lastI)) (local.get $p))))
            (then
              (i32.store (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $cc) (i32.const 16)) (i32.const 0))) (local.get $o))
              (i32.store (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $cc) (i32.const 16)) (i32.const 4))) (local.get $p))
              (i32.store (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $cc) (i32.const 16)) (i32.const 8))) (i32.const 0))
              (i32.store (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $cc) (i32.const 16)) (i32.const 12))) (i32.const 0))
              (local.set $lastO (local.get $o))
              (local.set $lastP (local.get $p))
              (local.set $lastD (i32.const 0))
              (local.set $lastI (i32.const 0))
              (local.set $haveCh (i32.const 1))
              (local.set $cc (i32.add (local.get $cc) (i32.const 1)))
            )
          )
          (if
            (i32.eq (local.get $kind) (i32.const 1))
            (then
              (local.set $lastD (i32.add (local.get $lastD) (local.get $cnt)))
              (i32.store (i32.add (global.get $CHANGES) (i32.add (i32.mul (i32.sub (local.get $cc) (i32.const 1)) (i32.const 16)) (i32.const 8))) (local.get $lastD))
              (local.set $o (i32.add (local.get $o) (local.get $cnt)))
              (local.set $deleted (i32.add (local.get $deleted) (local.get $cnt)))
            )
            (else
              (local.set $lastI (i32.add (local.get $lastI) (local.get $cnt)))
              (i32.store (i32.add (global.get $CHANGES) (i32.add (i32.mul (i32.sub (local.get $cc) (i32.const 1)) (i32.const 16)) (i32.const 12))) (local.get $lastI))
              (local.set $p (i32.add (local.get $p) (local.get $cnt)))
              (local.set $inserted (i32.add (local.get $inserted) (local.get $cnt)))
            )
          )
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $loop)
    )
  )
  (local.set $i (i32.const 0))
  (block
    $hdone
    (loop
      $hloop
      (br_if $hdone (i32.ge_u (local.get $i) (local.get $cc)))
      (if
        (i32.and (i32.ne (local.get $hunkHas) (i32.const 0)) (i32.le_u (i32.sub (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $i) (i32.const 16)) (i32.const 0)))) (local.get $hunkLast)) (i32.const 6)))
        (then
          (i32.store (i32.add (global.get $HUNKS) (i32.add (i32.mul (i32.sub (local.get $hc) (i32.const 1)) (i32.const 8)) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $HUNKS) (i32.add (i32.mul (i32.sub (local.get $hc) (i32.const 1)) (i32.const 8)) (i32.const 4)))) (i32.const 1)))
        )
        (else
          (i32.store (i32.add (global.get $HUNKS) (i32.add (i32.mul (local.get $hc) (i32.const 8)) (i32.const 0))) (local.get $i))
          (i32.store (i32.add (global.get $HUNKS) (i32.add (i32.mul (local.get $hc) (i32.const 8)) (i32.const 4))) (i32.const 1))
          (local.set $hc (i32.add (local.get $hc) (i32.const 1)))
        )
      )
      (local.set $hunkLast (i32.add (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $i) (i32.const 16)) (i32.const 0)))) (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $i) (i32.const 16)) (i32.const 8))))))
      (local.set $hunkHas (i32.const 1))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $hloop)
    )
  )
  (local.set $out (call $lit (local.get $out) (i32.const 50000000) (i32.const 15)))
  (local.set $out (call $lit (local.get $out) (i32.const 50000016) (i32.const 4)))
  (local.set $out (call $itoa (local.get $out) (local.get $n)))
  (local.set $out (call $lit (local.get $out) (i32.const 50000020) (i32.const 5)))
  (local.set $out (call $itoa (local.get $out) (local.get $m)))
  (local.set $out (call $lit (local.get $out) (i32.const 50000025) (i32.const 7)))
  (local.set $out (call $itoa (local.get $out) (local.get $hc)))
  (local.set $out (call $lit (local.get $out) (i32.const 50000032) (i32.const 9)))
  (local.set $out (call $itoa (local.get $out) (local.get $deleted)))
  (local.set $out (call $lit (local.get $out) (i32.const 50000041) (i32.const 10)))
  (local.set $out (call $itoa (local.get $out) (local.get $inserted)))
  (i32.store8 (local.get $out) (i32.const 10))
  (local.set $out (i32.add (local.get $out) (i32.const 1)))
  (local.set $h (i32.const 0))
  (block
    $alldone
    (loop
      $hunkloop
      (br_if $alldone (i32.ge_u (local.get $h) (local.get $hc)))
      (local.set $hs (i32.load (i32.add (global.get $HUNKS) (i32.add (i32.mul (local.get $h) (i32.const 8)) (i32.const 0)))))
      (local.set $hn (i32.load (i32.add (global.get $HUNKS) (i32.add (i32.mul (local.get $h) (i32.const 8)) (i32.const 4)))))
      (local.set $co (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $hs) (i32.const 16)) (i32.const 0)))))
      (local.set $cp (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $hs) (i32.const 16)) (i32.const 4)))))
      (local.set $ci2 (i32.add (local.get $hs) (i32.sub (local.get $hn) (i32.const 1))))
      (if
        (i32.gt_s (local.get $co) (i32.const 3))
        (then (local.set $oldStart (i32.sub (local.get $co) (i32.const 3))))
        (else (local.set $oldStart (i32.const 0)))
      )
      (local.set $newStart (i32.sub (local.get $cp) (i32.sub (local.get $co) (local.get $oldStart))))
      (local.set $after (i32.sub (local.get $n) (i32.add (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 0)))) (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 8)))))))
      (if (i32.gt_s (local.get $after) (i32.const 3)) (then (local.set $after (i32.const 3))))
      (local.set $oldEnd (i32.add (i32.add (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 0)))) (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 8))))) (local.get $after)))
      (local.set $newEnd (i32.add (i32.add (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 4)))) (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 12))))) (local.get $after)))
      (i32.store8 (local.get $out) (i32.const 64))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (i32.store8 (local.get $out) (i32.const 32))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (local.set $out (call $itoa (local.get $out) (i32.add (local.get $oldStart) (i32.const 1))))
      (i32.store8 (local.get $out) (i32.const 32))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (local.set $out (call $itoa (local.get $out) (i32.sub (local.get $oldEnd) (local.get $oldStart))))
      (i32.store8 (local.get $out) (i32.const 32))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (local.set $out (call $itoa (local.get $out) (i32.add (local.get $newStart) (i32.const 1))))
      (i32.store8 (local.get $out) (i32.const 32))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (local.set $out (call $itoa (local.get $out) (i32.sub (local.get $newEnd) (local.get $newStart))))
      (i32.store8 (local.get $out) (i32.const 10))
      (local.set $out (i32.add (local.get $out) (i32.const 1)))
      (local.set $at (local.get $oldStart))
      (local.set $ci2 (local.get $hs))
      (block
        $cldone
        (loop
          $cloop
          (br_if $cldone (i32.ge_u (local.get $ci2) (i32.add (local.get $hs) (local.get $hn))))
          (local.set $co (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 0)))))
          (local.set $cp (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 4)))))
          (local.set $cd (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 8)))))
          (local.set $ci (i32.load (i32.add (global.get $CHANGES) (i32.add (i32.mul (local.get $ci2) (i32.const 16)) (i32.const 12)))))
          (block
            $kdone
            (loop
              $kloop
              (br_if $kdone (i32.ge_u (local.get $at) (local.get $co)))
              (local.set $out (call $wline (local.get $out) (i32.const 61) (i32.load (i32.add (global.get $OLD_STARTS) (i32.mul (local.get $at) (i32.const 4)))) (i32.load (i32.add (global.get $OLD_LENS) (i32.mul (local.get $at) (i32.const 4))))))
              (local.set $at (i32.add (local.get $at) (i32.const 1)))
              (br $kloop)
            )
          )
          (local.set $i (i32.const 0))
          (block
            $ddone
            (loop
              $dloop
              (br_if $ddone (i32.ge_u (local.get $i) (local.get $cd)))
              (local.set $out (call $wline (local.get $out) (i32.const 45) (i32.load (i32.add (global.get $OLD_STARTS) (i32.mul (i32.add (local.get $co) (local.get $i)) (i32.const 4)))) (i32.load (i32.add (global.get $OLD_LENS) (i32.mul (i32.add (local.get $co) (local.get $i)) (i32.const 4))))))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $dloop)
            )
          )
          (local.set $i (i32.const 0))
          (block
            $idone
            (loop
              $iloop
              (br_if $idone (i32.ge_u (local.get $i) (local.get $ci)))
              (local.set $out (call $wline (local.get $out) (i32.const 43) (i32.load (i32.add (global.get $NEW_STARTS) (i32.mul (i32.add (local.get $cp) (local.get $i)) (i32.const 4)))) (i32.load (i32.add (global.get $NEW_LENS) (i32.mul (i32.add (local.get $cp) (local.get $i)) (i32.const 4))))))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $iloop)
            )
          )
          (local.set $at (i32.add (local.get $co) (local.get $cd)))
          (local.set $ci2 (i32.add (local.get $ci2) (i32.const 1)))
          (br $cloop)
        )
      )
      (block
        $tdone
        (loop
          $tloop
          (br_if $tdone (i32.ge_u (local.get $at) (local.get $oldEnd)))
          (local.set $out (call $wline (local.get $out) (i32.const 61) (i32.load (i32.add (global.get $OLD_STARTS) (i32.mul (local.get $at) (i32.const 4)))) (i32.load (i32.add (global.get $OLD_LENS) (i32.mul (local.get $at) (i32.const 4))))))
          (local.set $at (i32.add (local.get $at) (i32.const 1)))
          (br $tloop)
        )
      )
      (local.set $h (i32.add (local.get $h) (i32.const 1)))
      (br $hunkloop)
    )
  )
  (i32.sub (local.get $out) (local.get $start))
)

(func
  (export "diff_case")
  (param $op i32)
  (param $ol i32)
  (param $np i32)
  (param $nl i32)
  (result i32)
  (local $oc i32)
  (local $nc i32)
  (local $i i32)
  (local $j i32)
  (local $pre i32)
  (local $suf i32)
  (local $n2 i32)
  (local $m2 i32)
  (local $na i32)
  (local $nk i32)
  (local $s i32)
  (local $ai i32)
  (local $aj i32)
  (local $pi i32)
  (local $pj i32)
  (local $ni i32)
  (local $nj i32)
  (local $sn i32)
  (local $sm i32)
  (local $rc i32)
  (local $w i32)
  (local $tmp i32)
  (local $candCount i32)
  (local $lisLen i32)
  (local $gen i32)
  (local $ok i32)
  (local $x i32)
  (local $y i32)
  (local $rs i32) (local $rpi i32) (local $rpj i32) (local $rni i32) (local $rnj i32)
  (local $rsn i32) (local $rsm i32) (local $rmerged i32) (local $rrc i32) (local $racc i32)
  (local $rk i32) (local $rchanged i32) (local $rpass i32) (local $rlo i32) (local $rhi i32)
  (local $rsum i32) (local $rbad i32) (local $rbound i32)
  (memory.fill (global.get $HT) (i32.const 0) (i32.const 2097152))
  (global.set $next_id (i32.const 0))
  (local.set $oc (call $scan_lines (local.get $op) (local.get $ol) (global.get $OLD_STARTS) (global.get $OLD_LENS)))
  (local.set $nc (call $scan_lines (local.get $np) (local.get $nl) (global.get $NEW_STARTS) (global.get $NEW_LENS)))
  (if
    (i32.or (i32.gt_u (local.get $oc) (i32.const 65536)) (i32.gt_u (local.get $nc) (i32.const 65536)))
    (then (return (i32.const -1)))
  )
  (local.set $i (i32.const 0))
  (block
    $done
    (loop
      $loop
      (br_if $done (i32.ge_u (local.get $i) (local.get $oc)))
      (i32.store (i32.add (global.get $OLD_IDS) (i32.mul (local.get $i) (i32.const 4))) (call $intern (i32.load (i32.add (global.get $OLD_STARTS) (i32.mul (local.get $i) (i32.const 4)))) (i32.load (i32.add (global.get $OLD_LENS) (i32.mul (local.get $i) (i32.const 4))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $loop)
    )
  )
  (local.set $i (i32.const 0))
  (block
    $done2
    (loop
      $loop2
      (br_if $done2 (i32.ge_u (local.get $i) (local.get $nc)))
      (i32.store (i32.add (global.get $NEW_IDS) (i32.mul (local.get $i) (i32.const 4))) (call $intern (i32.load (i32.add (global.get $NEW_STARTS) (i32.mul (local.get $i) (i32.const 4)))) (i32.load (i32.add (global.get $NEW_LENS) (i32.mul (local.get $i) (i32.const 4))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $loop2)
    )
  )
  (if (i32.gt_u (global.get $next_id) (i32.const 131072)) (then (return (i32.const -1))))
  (local.set $pre (i32.const 0))
  (block
    $pdone
    (loop
      $ploop
      (br_if $pdone (i32.or (i32.ge_u (local.get $pre) (local.get $oc)) (i32.ge_u (local.get $pre) (local.get $nc))))
      (br_if $pdone (i32.ne (i32.load (i32.add (global.get $OLD_IDS) (i32.mul (local.get $pre) (i32.const 4)))) (i32.load (i32.add (global.get $NEW_IDS) (i32.mul (local.get $pre) (i32.const 4))))))
      (local.set $pre (i32.add (local.get $pre) (i32.const 1)))
      (br $ploop)
    )
  )
  (local.set $suf (i32.const 0))
  (block
    $sdone
    (loop
      $sloop
      (br_if $sdone (i32.or (i32.ge_u (local.get $suf) (i32.sub (local.get $oc) (local.get $pre))) (i32.ge_u (local.get $suf) (i32.sub (local.get $nc) (local.get $pre)))))
      (br_if $sdone (i32.ne (i32.load (i32.add (global.get $OLD_IDS) (i32.mul (i32.sub (i32.sub (local.get $oc) (i32.const 1)) (local.get $suf)) (i32.const 4)))) (i32.load (i32.add (global.get $NEW_IDS) (i32.mul (i32.sub (i32.sub (local.get $nc) (i32.const 1)) (local.get $suf)) (i32.const 4))))))
      (local.set $suf (i32.add (local.get $suf) (i32.const 1)))
      (br $sloop)
    )
  )
  (local.set $n2 (i32.sub (i32.sub (local.get $oc) (local.get $pre)) (local.get $suf)))
  (local.set $m2 (i32.sub (i32.sub (local.get $nc) (local.get $pre)) (local.get $suf)))
  (memory.fill (global.get $FREQ_A) (i32.const 0) (i32.const 524288))
  (memory.fill (global.get $FREQ_B) (i32.const 0) (i32.const 524288))
  (local.set $i (i32.const 0))
  (block
    $fdone
    (loop
      $floop
      (br_if $fdone (i32.ge_u (local.get $i) (local.get $n2)))
      (local.set $tmp (i32.load (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (local.get $pre) (local.get $i)) (i32.const 4)))))
      (i32.store (i32.add (global.get $FREQ_A) (i32.mul (local.get $tmp) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $FREQ_A) (i32.mul (local.get $tmp) (i32.const 4)))) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $floop)
    )
  )
  (local.set $j (i32.const 0))
  (block
    $fdone2
    (loop
      $floop2
      (br_if $fdone2 (i32.ge_u (local.get $j) (local.get $m2)))
      (local.set $tmp (i32.load (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (local.get $pre) (local.get $j)) (i32.const 4)))))
      (i32.store (i32.add (global.get $FREQ_B) (i32.mul (local.get $tmp) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $FREQ_B) (i32.mul (local.get $tmp) (i32.const 4)))) (i32.const 1)))
      (local.set $j (i32.add (local.get $j) (i32.const 1)))
      (br $floop2)
    )
  )
  (memory.fill (global.get $POSB) (i32.const 255) (i32.const 524288))
  (local.set $j (i32.const 0))
  (block
    $pbdone
    (loop
      $pbloop
      (br_if $pbdone (i32.ge_u (local.get $j) (local.get $m2)))
      (local.set $tmp (i32.load (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (local.get $pre) (local.get $j)) (i32.const 4)))))
      (if
        (i32.eq (i32.load (i32.add (global.get $FREQ_B) (i32.mul (local.get $tmp) (i32.const 4)))) (i32.const 1))
        (then (i32.store (i32.add (global.get $POSB) (i32.mul (local.get $tmp) (i32.const 4))) (local.get $j)))
      )
      (local.set $j (i32.add (local.get $j) (i32.const 1)))
      (br $pbloop)
    )
  )
  (local.set $candCount (i32.const 0))
  (local.set $i (i32.const 0))
  (block
    $cdone
    (loop
      $cloop
      (br_if $cdone (i32.ge_u (local.get $i) (local.get $n2)))
      (local.set $tmp (i32.load (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (local.get $pre) (local.get $i)) (i32.const 4)))))
      (if
        (i32.and (i32.eq (i32.load (i32.add (global.get $FREQ_A) (i32.mul (local.get $tmp) (i32.const 4)))) (i32.const 1)) (i32.eq (i32.load (i32.add (global.get $FREQ_B) (i32.mul (local.get $tmp) (i32.const 4)))) (i32.const 1)))
        (then
          (i32.store (i32.add (global.get $CAND_I) (i32.mul (local.get $candCount) (i32.const 4))) (local.get $i))
          (i32.store (i32.add (global.get $CAND_J) (i32.mul (local.get $candCount) (i32.const 4))) (i32.load (i32.add (global.get $POSB) (i32.mul (local.get $tmp) (i32.const 4)))))
          (local.set $candCount (i32.add (local.get $candCount) (i32.const 1)))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $cloop)
    )
  )
  (local.set $lisLen (call $lis (global.get $CAND_J) (local.get $candCount)))
  (local.set $na (local.get $lisLen))
  (local.set $i (i32.const 0))
  (block
    $adone
    (loop
      $aloop
      (br_if $adone (i32.ge_u (local.get $i) (local.get $na)))
      (local.set $tmp (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $i) (i32.const 4)))))
      (i32.store (i32.add (global.get $ANCH_I) (i32.mul (local.get $i) (i32.const 4))) (i32.load (i32.add (global.get $CAND_I) (i32.mul (local.get $tmp) (i32.const 4)))))
      (i32.store (i32.add (global.get $ANCH_J) (i32.mul (local.get $i) (i32.const 4))) (i32.load (i32.add (global.get $CAND_J) (i32.mul (local.get $tmp) (i32.const 4)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $aloop)
    )
  )
  (local.set $nk (i32.const 0))
  (local.set $s (i32.const 0))
  (block
    $gdone
    (loop
      $gloop
      (br_if $gdone (i32.ge_u (local.get $s) (local.get $na)))
      (local.set $ai (i32.load (i32.add (global.get $ANCH_I) (i32.mul (local.get $s) (i32.const 4)))))
      (local.set $aj (i32.load (i32.add (global.get $ANCH_J) (i32.mul (local.get $s) (i32.const 4)))))
      (if
        (i32.gt_u (local.get $nk) (i32.const 0))
        (then
          (local.set $pi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $nk) (i32.const 1)) (i32.const 4)))))
          (local.set $pj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $nk) (i32.const 1)) (i32.const 4)))))
        )
        (else (local.set $pi (i32.const -1)) (local.set $pj (i32.const -1)))
      )
      (if
        (i32.lt_u (i32.add (local.get $s) (i32.const 1)) (local.get $na))
        (then
          (local.set $ni (i32.load (i32.add (global.get $ANCH_I) (i32.mul (i32.add (local.get $s) (i32.const 1)) (i32.const 4)))))
          (local.set $nj (i32.load (i32.add (global.get $ANCH_J) (i32.mul (i32.add (local.get $s) (i32.const 1)) (i32.const 4)))))
        )
        (else (local.set $ni (local.get $n2)) (local.set $nj (local.get $m2)))
      )
      (local.set $ok (i32.const 1))
      (global.set $mark_gen (i32.add (global.get $mark_gen) (i32.const 1)))
      (local.set $gen (global.get $mark_gen))
      (local.set $x (i32.add (local.get $pi) (i32.const 1)))
      (block
        $m1done
        (loop
          $m1
          (br_if $m1done (i32.ge_s (local.get $x) (local.get $ai)))
          (local.set $tmp (i32.load (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (local.get $pre) (local.get $x)) (i32.const 4)))))
          (i32.store (i32.add (global.get $MARK) (i32.mul (local.get $tmp) (i32.const 4))) (local.get $gen))
          (local.set $x (i32.add (local.get $x) (i32.const 1)))
          (br $m1)
        )
      )
      (local.set $y (i32.add (local.get $aj) (i32.const 1)))
      (block
        $c1done
        (loop
          $c1
          (br_if $c1done (i32.ge_s (local.get $y) (local.get $nj)))
          (local.set $tmp (i32.load (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (local.get $pre) (local.get $y)) (i32.const 4)))))
          (if
            (i32.eq (i32.load (i32.add (global.get $MARK) (i32.mul (local.get $tmp) (i32.const 4)))) (local.get $gen))
            (then (local.set $ok (i32.const 0)) (br $c1done))
          )
          (local.set $y (i32.add (local.get $y) (i32.const 1)))
          (br $c1)
        )
      )
      (if
        (local.get $ok)
        (then
          (global.set $mark_gen (i32.add (global.get $mark_gen) (i32.const 1)))
          (local.set $gen (global.get $mark_gen))
          (local.set $x (i32.add (local.get $ai) (i32.const 1)))
          (block
            $m1done
            (loop
              $m1
              (br_if $m1done (i32.ge_s (local.get $x) (local.get $ni)))
              (local.set $tmp (i32.load (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (local.get $pre) (local.get $x)) (i32.const 4)))))
              (i32.store (i32.add (global.get $MARK) (i32.mul (local.get $tmp) (i32.const 4))) (local.get $gen))
              (local.set $x (i32.add (local.get $x) (i32.const 1)))
              (br $m1)
            )
          )
          (local.set $y (i32.add (local.get $pj) (i32.const 1)))
          (block
            $c1done
            (loop
              $c1
              (br_if $c1done (i32.ge_s (local.get $y) (local.get $aj)))
              (local.set $tmp (i32.load (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (local.get $pre) (local.get $y)) (i32.const 4)))))
              (if
                (i32.eq (i32.load (i32.add (global.get $MARK) (i32.mul (local.get $tmp) (i32.const 4)))) (local.get $gen))
                (then (local.set $ok (i32.const 0)) (br $c1done))
              )
              (local.set $y (i32.add (local.get $y) (i32.const 1)))
              (br $c1)
            )
          )
        )
      )
      (if
        (local.get $ok)
        (then
          (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $nk) (i32.const 4))) (local.get $ai))
          (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $nk) (i32.const 4))) (local.get $aj))
          (local.set $nk (i32.add (local.get $nk) (i32.const 1)))
        )
      )
      (local.set $s (i32.add (local.get $s) (i32.const 1)))
      (br $gloop)
    )
  )
(local.set $rs (i32.const 0))
(block
  $segddone
  (loop
    $segdloop
    (br_if $segddone (i32.gt_u (local.get $rs) (local.get $nk)))
    (if
      (i32.eqz (local.get $rs))
      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
      (else
        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rs) (i32.const 1)) (i32.const 4)))))
        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rs) (i32.const 1)) (i32.const 4)))))
      )
    )
    (if
      (i32.eq (local.get $rs) (local.get $nk))
      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
      (else
        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rs) (i32.const 4)))))
        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rs) (i32.const 4)))))
      )
    )
    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
    (if
      (i32.eqz (local.get $rsn))
      (then (local.set $rmerged (local.get $rsm)))
      (else
        (if
          (i32.eqz (local.get $rsm))
          (then (local.set $rmerged (local.get $rsn)))
          (else
            (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
            (if
              (i32.lt_s (local.get $rrc) (i32.const 0))
              (then (local.set $rmerged (i32.const -1)))
              (else
                (local.set $racc (i32.const 0))
                (local.set $rk (i32.const 0))
                (block
                  $ddone
                  (loop
                    $dloop
                    (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                    (if
                      (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                      (then
                        (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                      )
                    )
                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                    (br $dloop)
                  )
                )
                (local.set $rmerged (local.get $racc))
              )
            )
          )
        )
      )
    )
    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rs) (i32.const 4))) (local.get $rmerged))
    (local.set $rs (i32.add (local.get $rs) (i32.const 1)))
    (br $segdloop)
  )
)
(local.set $rpass (i32.const 0))
(block
  $alldone
  (loop
    $passloop
    (br_if $alldone (i32.ge_u (local.get $rpass) (i32.const 8)))
    (local.set $rchanged (i32.const 0))
    (local.set $rs (i32.const 0))
    (block
      $scandone
      (loop
        $scanloop
        (br_if $scandone (i32.gt_u (local.get $rs) (local.get $nk)))
        (br_if $scandone (local.get $rchanged))
        (if
          (i32.ge_s (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rs) (i32.const 4)))) (i32.const 6))
          (then
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 1)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 2)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 4)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 8)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 16)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 32)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 64)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 128)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (local.get $rs))
                (local.set $rhi (i32.add (local.get $rs) (i32.const 256)))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 1)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 2)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 4)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 8)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 16)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 32)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 64)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 128)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (if
              (i32.eqz (local.get $rchanged))
              (then
                (local.set $rlo (i32.sub (local.get $rs) (i32.const 256)))
                (local.set $rhi (local.get $rs))
                (if
                  (i32.and (i32.ge_s (local.get $rlo) (i32.const 0)) (i32.le_u (local.get $rhi) (local.get $nk)))
                  (then
                    (if
                      (i32.eqz (local.get $rlo))
                      (then (local.set $rpi (i32.const -1)) (local.set $rpj (i32.const -1)))
                      (else
                        (local.set $rpi (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                        (local.set $rpj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.sub (local.get $rlo) (i32.const 1)) (i32.const 4)))))
                      )
                    )
                    (if
                      (i32.eq (local.get $rhi) (local.get $nk))
                      (then (local.set $rni (local.get $n2)) (local.set $rnj (local.get $m2)))
                      (else
                        (local.set $rni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $rhi) (i32.const 4)))))
                        (local.set $rnj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $rhi) (i32.const 4)))))
                      )
                    )
                    (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                    (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                    (if
                      (i32.le_u (i32.add (local.get $rsn) (local.get $rsm)) (i32.const 1024))
                      (then
                        (local.set $rsum (i32.const 0))
                        (local.set $rk (local.get $rlo))
                        (local.set $rbad (i32.const 0))
                        (block
                          $sumdone
                          (loop
                            $sumloop
                            (br_if $sumdone (i32.gt_u (local.get $rk) (local.get $rhi)))
                            (if
                              (i32.eq (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4)))) (i32.const -1))
                              (then (local.set $rbad (i32.const 1)))
                            )
                            (local.set $rsum (i32.add (local.get $rsum) (i32.load (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))))))
                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                            (br $sumloop)
                          )
                        )
                        (if
                          (i32.ge_s (local.get $rsn) (local.get $rsm))
                          (then (local.set $rbound (i32.sub (local.get $rsn) (local.get $rsm))))
                          (else (local.set $rbound (i32.sub (local.get $rsm) (local.get $rsn))))
                        )
                        (if
                          (i32.and (i32.eqz (local.get $rbad)) (i32.gt_s (local.get $rsum) (local.get $rbound)))
                          (then
                            (local.set $rsn (i32.sub (local.get $rni) (i32.add (local.get $rpi) (i32.const 1))))
                            (local.set $rsm (i32.sub (local.get $rnj) (i32.add (local.get $rpj) (i32.const 1))))
                            (if
                              (i32.eqz (local.get $rsn))
                              (then (local.set $rmerged (local.get $rsm)))
                              (else
                                (if
                                  (i32.eqz (local.get $rsm))
                                  (then (local.set $rmerged (local.get $rsn)))
                                  (else
                                    (local.set $rrc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpi)) (i32.const 1)) (i32.const 4))) (local.get $rsn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $rpj)) (i32.const 1)) (i32.const 4))) (local.get $rsm) (global.get $RTMP2)))
                                    (if
                                      (i32.lt_s (local.get $rrc) (i32.const 0))
                                      (then (local.set $rmerged (i32.const -1)))
                                      (else
                                        (local.set $racc (i32.const 0))
                                        (local.set $rk (i32.const 0))
                                        (block
                                          $ddone
                                          (loop
                                            $dloop
                                            (br_if $ddone (i32.ge_u (local.get $rk) (local.get $rrc)))
                                            (if
                                              (i32.ne (i32.load (i32.add (global.get $RTMP2) (i32.mul (local.get $rk) (i32.const 8)))) (i32.const 0))
                                              (then
                                                (local.set $racc (i32.add (local.get $racc) (i32.load (i32.add (global.get $RTMP2) (i32.add (i32.mul (local.get $rk) (i32.const 8)) (i32.const 4))))))
                                              )
                                            )
                                            (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                            (br $dloop)
                                          )
                                        )
                                        (local.set $rmerged (local.get $racc))
                                      )
                                    )
                                  )
                                )
                              )
                            )
                            (if
                              (i32.and (i32.ge_s (local.get $rmerged) (i32.const 0)) (i32.lt_s (local.get $rmerged) (local.get $rsum)))
                              (then
                                (local.set $rk (local.get $rlo))
                                (block
                                  $kdone
                                  (loop
                                    $kloop
                                    (br_if $kdone (i32.ge_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $KEPT_I) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_I) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (i32.store (i32.add (global.get $KEPT_J) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $KEPT_J) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $kloop)
                                  )
                                )
                                (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rlo) (i32.const 4))) (local.get $rmerged))
                                (local.set $rk (i32.add (local.get $rlo) (i32.const 1)))
                                (block
                                  $sdone
                                  (loop
                                    $sloop
                                    (br_if $sdone (i32.gt_u (local.get $rk) (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo)))))
                                    (i32.store (i32.add (global.get $SEGD) (i32.mul (local.get $rk) (i32.const 4))) (i32.load (i32.add (global.get $SEGD) (i32.mul (i32.add (local.get $rk) (i32.sub (local.get $rhi) (local.get $rlo))) (i32.const 4)))))
                                    (local.set $rk (i32.add (local.get $rk) (i32.const 1)))
                                    (br $sloop)
                                  )
                                )
                                (local.set $nk (i32.sub (local.get $nk) (i32.sub (local.get $rhi) (local.get $rlo))))
                                (local.set $rchanged (i32.const 1))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
          )
        )
        (local.set $rs (i32.add (local.get $rs) (i32.const 1)))
        (br $scanloop)
      )
    )
    (br_if $alldone (i32.eqz (local.get $rchanged)))
    (local.set $rpass (i32.add (local.get $rpass) (i32.const 1)))
    (br $passloop)
  )
)
  (local.set $w (i32.const 0))
  (if
    (i32.gt_u (local.get $pre) (i32.const 0))
    (then
      (i32.store (i32.add (global.get $RUNS) (i32.mul (i32.const 0) (i32.const 8))) (i32.const 0))
      (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.const 0) (i32.const 8)) (i32.const 4))) (local.get $pre))
      (local.set $w (i32.const 1))
    )
  )
  (local.set $pi (i32.const -1))
  (local.set $pj (i32.const -1))
  (local.set $s (i32.const 0))
  (block
    $segdone
    (loop
      $segloop
      (br_if $segdone (i32.gt_u (local.get $s) (local.get $nk)))
      (if
        (i32.lt_u (local.get $s) (local.get $nk))
        (then
          (local.set $ni (i32.load (i32.add (global.get $KEPT_I) (i32.mul (local.get $s) (i32.const 4)))))
          (local.set $nj (i32.load (i32.add (global.get $KEPT_J) (i32.mul (local.get $s) (i32.const 4)))))
        )
        (else (local.set $ni (local.get $n2)) (local.set $nj (local.get $m2)))
      )
      (local.set $sn (i32.sub (i32.sub (local.get $ni) (local.get $pi)) (i32.const 1)))
      (local.set $sm (i32.sub (i32.sub (local.get $nj) (local.get $pj)) (i32.const 1)))
      (if
        (i32.or (i32.ne (local.get $sn) (i32.const 0)) (i32.ne (local.get $sm) (i32.const 0)))
        (then
          (if
            (i32.eqz (local.get $sn))
            (then
              (if
                (i32.and (i32.gt_u (local.get $w) (i32.const 0)) (i32.eq (i32.load (i32.add (global.get $RUNS) (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)))) (i32.const 2)))
                (then
                  (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4)))) (local.get $sm)))
                )
                (else
                  (i32.store (i32.add (global.get $RUNS) (i32.mul (local.get $w) (i32.const 8))) (i32.const 2))
                  (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (local.get $w) (i32.const 8)) (i32.const 4))) (local.get $sm))
                  (local.set $w (i32.add (local.get $w) (i32.const 1)))
                )
              )
            )
            (else
              (if
                (i32.eqz (local.get $sm))
                (then
                  (if
                    (i32.and (i32.gt_u (local.get $w) (i32.const 0)) (i32.eq (i32.load (i32.add (global.get $RUNS) (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)))) (i32.const 1)))
                    (then
                      (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4)))) (local.get $sn)))
                    )
                    (else
                      (i32.store (i32.add (global.get $RUNS) (i32.mul (local.get $w) (i32.const 8))) (i32.const 1))
                      (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (local.get $w) (i32.const 8)) (i32.const 4))) (local.get $sn))
                      (local.set $w (i32.add (local.get $w) (i32.const 1)))
                    )
                  )
                )
                (else
                  (local.set $rc (call $myers_seg (i32.add (global.get $OLD_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $pi)) (i32.const 1)) (i32.const 4))) (local.get $sn) (i32.add (global.get $NEW_IDS) (i32.mul (i32.add (i32.add (local.get $pre) (local.get $pj)) (i32.const 1)) (i32.const 4))) (local.get $sm) (i32.add (global.get $RUNS) (i32.mul (local.get $w) (i32.const 8)))))
                  (if (i32.lt_s (local.get $rc) (i32.const 0)) (then (return (i32.const -1))))
                  (if
                    (i32.and (i32.gt_s (local.get $rc) (i32.const 0)) (i32.and (i32.gt_u (local.get $w) (i32.const 0)) (i32.eq (i32.load (i32.add (global.get $RUNS) (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)))) (i32.load (i32.add (global.get $RUNS) (i32.mul (local.get $w) (i32.const 8)))))))
                    (then
                      (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4)))) (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (local.get $w) (i32.const 8)) (i32.const 4))))))
                      (local.set $tmp (i32.const 1))
                      (block
                        $shdone
                        (loop
                          $shloop
                          (br_if $shdone (i32.ge_u (local.get $tmp) (local.get $rc)))
                          (i32.store (i32.add (global.get $RUNS) (i32.mul (i32.add (local.get $w) (i32.sub (local.get $tmp) (i32.const 1))) (i32.const 8))) (i32.load (i32.add (global.get $RUNS) (i32.mul (i32.add (local.get $w) (local.get $tmp)) (i32.const 8)))))
                          (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.add (local.get $w) (i32.sub (local.get $tmp) (i32.const 1))) (i32.const 8)) (i32.const 4))) (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.add (local.get $w) (local.get $tmp)) (i32.const 8)) (i32.const 4)))))
                          (local.set $tmp (i32.add (local.get $tmp) (i32.const 1)))
                          (br $shloop)
                        )
                      )
                      (local.set $w (i32.add (local.get $w) (i32.sub (local.get $rc) (i32.const 1))))
                    )
                    (else (local.set $w (i32.add (local.get $w) (local.get $rc))))
                  )
                )
              )
            )
          )
        )
      )
      (if
        (i32.lt_u (local.get $s) (local.get $nk))
        (then
          (if
            (i32.and (i32.gt_u (local.get $w) (i32.const 0)) (i32.eq (i32.load (i32.add (global.get $RUNS) (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)))) (i32.const 0)))
            (then
              (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4)))) (i32.const 1)))
            )
            (else
              (i32.store (i32.add (global.get $RUNS) (i32.mul (local.get $w) (i32.const 8))) (i32.const 0))
              (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (local.get $w) (i32.const 8)) (i32.const 4))) (i32.const 1))
              (local.set $w (i32.add (local.get $w) (i32.const 1)))
            )
          )
        )
      )
      (local.set $pi (local.get $ni))
      (local.set $pj (local.get $nj))
      (local.set $s (i32.add (local.get $s) (i32.const 1)))
      (br $segloop)
    )
  )
  (if
    (i32.gt_u (local.get $suf) (i32.const 0))
    (then
      (if
        (i32.and (i32.gt_u (local.get $w) (i32.const 0)) (i32.eq (i32.load (i32.add (global.get $RUNS) (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)))) (i32.const 0)))
        (then
          (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4))) (i32.add (i32.load (i32.add (global.get $RUNS) (i32.add (i32.mul (i32.sub (local.get $w) (i32.const 1)) (i32.const 8)) (i32.const 4)))) (local.get $suf)))
        )
        (else
          (i32.store (i32.add (global.get $RUNS) (i32.mul (local.get $w) (i32.const 8))) (i32.const 0))
          (i32.store (i32.add (global.get $RUNS) (i32.add (i32.mul (local.get $w) (i32.const 8)) (i32.const 4))) (local.get $suf))
          (local.set $w (i32.add (local.get $w) (i32.const 1)))
        )
      )
    )
  )
  (return (call $format (global.get $RUNS) (local.get $w) (local.get $oc) (local.get $nc) (global.get $OUT)))
)


  ;; literal strings for the patch header (data segment at 50,000,000)
  (data (i32.const 50000000) "makefun-diff/1 ")
  (data (i32.const 50000016) "old=")
  (data (i32.const 50000020) " new=")
  (data (i32.const 50000025) " hunks=")
  (data (i32.const 50000032) " deleted=")
  (data (i32.const 50000041) " inserted=")
)
