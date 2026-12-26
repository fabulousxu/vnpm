import Vnpm.Runtime.Trace

namespace Tests.TraceState

open Vnpm Vnpm.CLI Vnpm.CLI.Trace Vnpm.Config Vnpm.Runtime.Trace System

private def stamp := "2026-12-21T01_30_01_004Z"

private def check (test : Bool) (reason : String) : IO Unit := do
  unless test do throw (IO.userError ("TraceState: " ++ reason))

private def logs (dir : FilePath) : IO (List String) := do
  let files ← (← dir.readDir).toList.filterM fun file => do
    return (← file.path.metadata).type == .file
  return (files.map (·.path.toString)).mergeSort

private def opening (dir : FilePath) (dest : Vnpm.Runtime.Trace.Destination) (limit := "Infinity") :
    List Event :=
  [event .verbose "logfile" s!"logs-max:{limit} dir:{dir / (dest.id ++ "-")}",
   event .verbose "logfile" ((file? dest.target).getD "no logfile created"),
   event .silly "logfile" "done cleaning log files"]

private def write (dest : Vnpm.Runtime.Trace.Destination) (rows : List Event) (buffered := 0) :
    IO Unit := do
  check (← writeRecords dest 0 rows buffered) "debug write failed"

-- test/lib/utils/log-file.js "init" and "max files per process".
-- The fixture emits the literal level "verb" and raw pause/resume controls.
private def rotationCases : IO Unit := do
  let defaults : LogPolicy := {}
  check (defaults.action "error" 4 49998 false == .write &&
    defaults.action "error" 4 49999 false == .rotate &&
    defaults.action "error" 5 49999 false == .close) "default 50000-event and five-file limits"
  IO.FS.withTempDir fun dir => do
    let dest ← reserve dir stamp true {perFile := 10, maxFiles := 20}
    let initial := event .error "buffered" "" :: opening dir dest
    write dest initial 2
    let errors := (List.range 50).map fun i => event .error s!"log {i}" ""
    write dest errors
    let controls := [("pause",""),("resume",""),("pause","")]
    let more := (List.range 50).map fun i => ("verb", s!"log {i}")
    check (← writeBatch dest 54 (controls ++ more) Prod.fst
      (fun n p => Vnpm.CLI.Trace.format s!"{n} {p.1}" p.2 "")) "raw log batch"
    dest.off
    write dest [event .error "ignored" ""]
    let files ← logs dir
    check (files.length == 11 && (← dest.files) == files) "file count and lexical order"
    let mut combined := ""
    for path in files, n in [:11] do
      let text ← IO.FS.readFile path
      let suffix := if n < 10 then "0" ++ toString n else toString n
      check (path == (dir / s!"{stamp}-debug-{suffix}.log").toString &&
        text.endsWith "\n" && (text.splitOn "\n").length == (if n < 10 then 11 else 5))
        "file name, count or final newline"
      combined := combined ++ text
    let expected := String.join (initial.zipIdx.map (fun (ev, n) => record n ev)) ++
      String.join ((List.range 50).map fun i => s!"{4 + i} error log {i}\n") ++
      String.join ((List.range 50).map fun i => s!"{54 + i} verb log {i}\n")
    check (combined == expected) "buffer contents, off or event numbering"
  IO.FS.withTempDir fun dir => do
    let dest ← reserve dir stamp true {perFile := 10, maxFiles := 5}
    write dest (opening dir dest) 1
    write dest ((List.range 50).map fun i => event .error s!"log {i}" "")
    write dest ((List.range 5).map fun i => event .verbose s!"ignored after maxlogs hit {i}" "")
    let files ← logs dir
    let some last := files.getLast? | throw (IO.userError "missing capped log")
    check (files.length == 5 && (← dest.files) == files &&
      (← IO.FS.readFile last).endsWith "49 error log 46\n") "process cap"
  IO.FS.withTempDir fun dir => do
    let dest ← reserve dir stamp true {perFile := 2, maxFiles := 2}
    write dest [event .error "" "a\nb", timed "ignored" 1 2, event .info "" "c"]
    let [one,two] ← dest.files | throw (IO.userError "rotation not eager")
    check ((← IO.FS.readFile one) == "0 error a\n0 error b\n1 info c\n" &&
      (← IO.FS.readFile two) == "") "event count vs physical lines"

-- Fail the sixth open on the filesystem, after the initial buffer has
-- already filled the first log. No prior file may be overwritten.
private def streamError : IO Unit := IO.FS.withTempDir fun dir => do
  let blocked := dir / (stamp ++ "-debug-05.log")
  IO.FS.createDir blocked
  let dest ← reserve dir stamp true {perFile := 1, maxFiles := 99}
  write dest (opening dir dest) 1
  let rows := (List.range 10).map fun i => event .verbose s!"log {i}" ""
  check (!(← writeRecords dest 3 rows)) "sixth open should fail"
  let files ← logs dir
  let [first,_,_,_,last] := files | throw (IO.userError "expected five surviving streams")
  let some issue ← dest.issue | throw (IO.userError "missing rotation diagnostic")
  check ((← dest.files) == files && (← blocked.isDir) &&
    (← IO.FS.readFile first).startsWith "0 verbose logfile logs-max:Infinity" &&
    (← IO.FS.readFile first).contains "1 verbose logfile " &&
    (← IO.FS.readFile last) == "5 verbose log 2\n" &&
    issue.level == .verbose && issue.body.contains "could not be created:") "stream error side effects"
  check (!(← writeRecords dest 6 rows) && (← logs dir) == files) "failed stream reopened"

-- test/lib/utils/log-file.js "turns off" and "delete log file while open".
private def offAndDelete : IO Unit := do
  IO.FS.withTempDir fun dir => do
    let dest ← reserve dir stamp true
    write dest (opening dir dest) 1
    write dest [event .error "test" ""]
    dest.off
    write dest [event .error "test2" ""]
    write dest (opening dir dest) 1
    let [path] ← logs dir | throw (IO.userError "reopening stopped stream")
    check ((← IO.FS.readFile path).endsWith "3 error test\n") "off must ignore all later events"
  IO.FS.withTempDir fun dir => do
    let dest ← reserve dir stamp true
    write dest (opening dir dest) 1
    write dest [event .error "" "log 1"]
    let [path] ← logs dir | throw (IO.userError "missing log to unlink")
    check ((← IO.FS.readFile path).endsWith "3 error log 1\n") "flush before unlink"
    IO.FS.removeFile path
    write dest [event .error "" "log 2"]
    check ((← logs dir) == []) "deleted open log reappeared"

-- test/lib/utils/log-file.js "rimraf error": attempt all five removals,
-- delete three real files and record both failures in the current file.
private def cleanupError : IO Unit := IO.FS.withTempDir fun dir => do
  let old := (List.range 10).map fun i =>
    dir / s!"2001-01-02T00_00_0{i / 2}_000Z-debug-{i % 2}.log"
  for path in old do IO.FS.writeFile path "hello"
  let dest ← reserve dir stamp true
  let some path := file? dest.target | throw (IO.userError "missing current log")
  let cfg := ({logTarget := dest.target} : Layers).set .cli {bindings := [("logs-max",.number 5)]}
  let attempted ← IO.mkRef #[]
  let failures ← cleanup cfg dir fun file => do
    attempted.modify (·.push file)
    if (← attempted.get).size > 3 then throw (IO.userError "bad rimraf")
    IO.FS.removeFile file
  write dest failures
  let content ← IO.FS.readFile path
  check ((← attempted.get).toList == old.take 5 && (← logs dir) ==
    ((old.drop 3).map FilePath.toString ++ [path])) "cleanup count or current log exclusion"
  check (content.startsWith "0 silly logfile start cleaning logs, removing 5 files\n" &&
    failures.length == 3) "removal diagnostics"
  for file in (old.drop 3).take 2 do
    check (content.contains s!"error removing log file {file} bad rimraf\n") "path and failure reason"

-- tap-snapshots/test/lib/utils/log-file.js.test.cjs at 7acc37758c66.
-- The only placeholders are the reference snapshot’s own path and date.
private def expectedLog : String := r#"0 verbose logfile logs-max:10 dir:{CWD}/{DATE}-
1 verbose logfile {CWD}/{DATE}-debug-0.log
2 silly logfile done cleaning log files
3 error no prefix
4 error prefix with prefix
5 error prefix 1 2 3
6 verbose { obj: { with: { many: [Object] } } }
7 verbose {"obj":{"with":{"many":{"props":1}}}}
8 verbose {
8 verbose   "obj": {
8 verbose     "with": {
8 verbose       "many": {
8 verbose         "props": 1
8 verbose       }
8 verbose     }
8 verbose   }
8 verbose }
9 verbose [ 'test', 'with', 'an', 'array' ]
10 verbose ["test","with","an","array"]
11 verbose [
11 verbose   "test",
11 verbose   "with",
11 verbose   "an",
11 verbose   "array"
11 verbose ]
12 verbose [ 'test', [ 'with', [ 'an', [Array] ] ] ]
13 verbose ["test",["with",["an",["array"]]]]
14 verbose [
14 verbose   "test",
14 verbose   [
14 verbose     "with",
14 verbose     [
14 verbose       "an",
14 verbose       [
14 verbose         "array"
14 verbose       ]
14 verbose     ]
14 verbose   ]
14 verbose ]
15 error pre has many errors Error: message
15 error pre     at stack trace line 0
15 error pre     at stack trace line 1
15 error pre     at stack trace line 2
15 error pre     at stack trace line 3
15 error pre     at stack trace line 4
15 error pre     at stack trace line 5
15 error pre     at stack trace line 6
15 error pre     at stack trace line 7
15 error pre     at stack trace line 8
15 error pre     at stack trace line 9 Error: message2
15 error pre     at stack trace line 0
15 error pre     at stack trace line 1
15 error pre     at stack trace line 2
15 error pre     at stack trace line 3
15 error pre     at stack trace line 4
15 error pre     at stack trace line 5
15 error pre     at stack trace line 6
15 error pre     at stack trace line 7
15 error pre     at stack trace line 8
15 error pre     at stack trace line 9
16 error nostack [Error: message]
"#

private def snapshot : IO Unit := IO.FS.withTempDir fun dir => do
  let dest ← reserve dir stamp true
  let obj : Json := .obj [("obj", .obj [("with", .obj [("many", .obj [("props", .num 1)])])])]
  let array : Json := .arr (["test","with","an","array"].map Json.str)
  let nested : Json := .arr [.str "test", .arr [.str "with", .arr [.str "an", .arr [.str "array"]]]]
  let frames := (List.range 10).map fun i => s!"    at stack trace line {i}"
  let values := [obj,array,nested].flatMap fun value =>
    [value,.str value.render,.str (value.render "  ")].map fun arg =>
      logEvent .verbose "" [.value arg]
  write dest (opening dir dest "10") 1
  write dest ([logEvent .error "" [.value (.str "no prefix")],
    logEvent .error "prefix" [.value (.str "with prefix")],
    logEvent .error "prefix" [.value (.num 1),.value (.num 2),.value (.num 3)]] ++ values ++
    [logEvent .error "pre" [.value (.str "has"),.value (.str "many"),.value (.str "errors"),
      .error "message" (some frames),.error "message2" (some frames)],
     logEvent .error "nostack" [.error "message" none]])
  let [path] ← logs dir | throw (IO.userError "log snapshot file count")
  let actual ← IO.FS.readFile path
  let expected := (expectedLog.replace "{CWD}" dir.toString).replace "{DATE}" stamp
  check (actual == expected) ("log-file snapshot mismatch:\n" ++ actual)

-- test/lib/utils/timers.js "logs timing events" and "finish unstarted timer".
private def timerEvents : IO Unit := do
  let clock := ((Clock.init 1000).start "foo" 1001).start "bar" 1002
  let (clock, bar) := clock.stop "bar" 1015
  let (stopped, foo) := clock.off.stop "foo" 1020
  let [ev] := bar.toList ++ foo.toList | throw (IO.userError "expected exactly one timer")
  check (record 0 ev == "0 timing bar Completed in 13ms\n" && stopped == clock.off)
    "timer delivery after off"
  let (unchanged, missing) := (Clock.init 1000).stop "foo" 1001
  let some ev := missing | throw (IO.userError "missing timer diagnostic")
  check (unchanged == Clock.init 1000 &&
    record 0 ev == "0 silly timing Tried to end timer that doesn't exist: foo\n") "unknown timer"
  let restarted := clock.start "npm" 1040
  check (restarted.running == [("npm",1040),("foo",1001)]) "replace start without reordering"

private def config (dir : FilePath) (dest : Vnpm.Runtime.Trace.Destination) (timing := true) : Layers :=
  let cfg := ({} : Layers).set .defaults (defaults default)
  let cfg := cfg.set .cli {bindings := [("logs-dir", .text dir.toString), ("timing", .flag timing),
    ("loglevel", .text "silly"), ("color", .text "never")]}
  {cfg with logTarget := dest.target, traceId := some dest.id}

private def newSession (dest : Vnpm.Runtime.Trace.Destination) (clock : Clock)
    (events : List Event := []) : IO Session := do
  return {
    dest, start := (← IO.monoMsNow) - 20, version := "v24.0.0", args := ⟨"npm", []⟩,
    command := none, early := false, events, delayed := [], clock}

private def readTiming (dir : FilePath) (id : String) : IO Json := do
  let text ← IO.FS.readFile (dir / (id ++ "-timing.json"))
  check (text.endsWith "\n") "timing JSON final newline"
  let .ok doc := Json.parse text | throw (IO.userError "malformed timing file")
  return doc

-- test/lib/utils/timers.js "writes file" and "fails to write file".
private def timerFile : IO Unit := IO.FS.withTempDir fun dir => do
  let (clock, foo) := ((Clock.init 1000).start "foo" 1002).stop "foo" 1010
  let (clock, total) := (clock.start "ohno" 1011).stop "npm" 1040
  let dest ← reserve dir "TIMING_FILE" false
  let session ← newSession dest clock
  let events := foo.toList ++ total.toList
  let result ← writeTiming (config dir dest) session events (clock.pending 40)
    (some (.obj [("some", .str "data")]))
  let doc ← readTiming dir dest.id
  check (result.level == .info && doc == .obj [("metadata", .obj [("some", .str "data")]),
    ("timers", .obj [("foo", .num 8),("npm", .num 40)]),
    ("unfinishedTimers", .obj [("ohno", .arr [.num 11,.num (-960)])])]) "timer data or signed offsets"
  let failed ← writeTiming (config (dir / "does" / "not" / "exist") dest) session events []
  check (failed.level == .warn && failed.key == "timing" &&
    failed.body.startsWith "could not write timing file:") "timing failure warning"

-- test/lib/npm.js "writes timing file": feed a live timer through the
-- real finish path and read both the debug stream and the timing report.
private def sessionFile : IO Unit := do
  for timing in [true,false] do
    IO.FS.withTempDir fun dir => do
      let dest ← reserve dir stamp true {timing}
      let cfg := config dir dest timing
      let loaded : Runtime.Loaded := {ctx := default, config := cfg, paths := ⟨"/test", "/prefix"⟩}
      let origin := 1700000000000
      let (clock, foo) := ((Clock.init origin).start "foo" (origin+3)).stop "foo" (origin+9)
      let events := [timed "npm:load" 0 2]
      let session ← newSession dest (clock.start "bar" (origin+10)) events
      write dest events
      let result ← finish loaded session {} session.start foo.toList
      let [path] ← dest.files | throw (IO.userError "session debug file")
      let debug ← IO.FS.readFile path
      let line := "silly unfinished npm timer bar 1700000000010\n"
      check (debug.contains line && result.stderr.contains line &&
        !result.stderr.contains "could not write timing file") "unfinished timer diagnostic"
      if timing then
        let doc ← readTiming dir dest.id
        let metadata := doc.get "metadata"
        let timers := doc.get "timers"
        let .num elapsed := timers.get "npm" | throw (IO.userError "npm duration")
        let delta := elapsed.mantissa - Int.ofNat origin
        check (metadata == .obj [("id", .str dest.id), ("command", .arr []),
            ("logfiles", .arr [.str path]), ("version", .str cfg.toolVersion)] &&
          timers.get "foo" == .num 6 && timers.get "npm:load" == .num 2 &&
          elapsed.exponent == 0 && elapsed.mantissa ≥ 0 &&
          doc.get "unfinishedTimers" == .obj [("bar", .arr [.num 10, .num delta])])
          "session timing metadata, durations and live pair"
      else
        check ((← logs dir) == [path] && !debug.contains " timing " &&
          !result.stderr.contains " timing ") "timing disabled"
      write dest [event .info "" "late"]
      check ((← IO.FS.readFile path) == debug) "finish must turn off the debug stream"

-- npm.finish supplies the current paths before the timing notice and
-- final diagnostics, which may themselves fill more debug streams.
private def rotatedTiming : IO Unit := IO.FS.withTempDir fun dir => do
  let dest ← reserve dir stamp true {perFile := 2, timing := true}
  let cfg := config dir dest
  let loaded : Runtime.Loaded := {ctx := default, config := cfg, paths := ⟨"/test", "/prefix"⟩}
  let session ← newSession dest ((Clock.init 1000).start "pending" 1001)
  let events := [timed "test" 1 2, timed "test" 2 9]
  let _ ← finish loaded session {} session.start events
  let doc ← readTiming dir stamp
  let files ← dest.files
  check (files.length == 5 && (doc.get "metadata").get "logfiles" ==
    .arr ((files.take 3).map Json.str) && (doc.get "timers").get "test" == .num 7)
    "rotated paths at timing write and last duration for repeated timer names"

def run : IO Unit := do
  rotationCases
  streamError
  offAndDelete
  cleanupError
  snapshot
  timerEvents
  timerFile
  sessionFile
  rotatedTiming

end Tests.TraceState
