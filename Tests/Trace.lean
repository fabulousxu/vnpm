import Vnpm.CLI.TraceError
import Vnpm.Runtime.PeerFailure

namespace Tests.Trace

open Vnpm.CLI Vnpm.CLI.Trace Vnpm.Config

open Vnpm.Runtime

private def reports (cfg : Layers) : IO Unit := IO.FS.withTempDir fun temp => do
  -- npm/lib/utils/explain-eresolve.js and lib/utils/error-message.js
  let id := "2026-12-21T01_30_01_004Z"
  let dir ← IO.FS.realPath temp
  let log := (dir / (id ++ "-debug-0.log")).toString
  let report := (dir / (id ++ "-eresolve-report.txt")).toString
  let draft : Vnpm.Graph.PeerReport.Report :=
    {owner := .obj [("name",.str "garden"),("version",.str "3.4.5")], edge := .obj [], current := none}
  let cfg := cfg.set .cli {bindings := [("json",.flag true),("color",.text "always")]}
  let doc := PeerReport.document ⟨draft, draft, 4⟩ true (some log)
  unless doc.startsWith ("'Log files:\n" ++ log ++ "\n\n# npm resolution error report\n\n") &&
      doc.contains "--no-strict-peer-deps" && !doc.contains "\x1b" &&
      PeerFailure.logId? (some log) == some id && PeerFailure.logId? (some report) == none &&
      PeerFailure.logId? none == none do throw (IO.userError "report metadata")
  let .saved file ← PeerFailure.publish dir id doc | throw (IO.userError "create report")
  let .failed reason ← PeerFailure.publish dir id "replacement" | throw (IO.userError "report replaced")
  unless reason.contains "EEXIST" && file == report && (← IO.FS.readFile report) == doc do
    throw (IO.userError "report collision")
  let .failed _ ← PeerFailure.publish dir ("other/" ++ id) doc | throw (IO.userError "report id")
  let .failed _ ← PeerFailure.publish (dir / "missing") id doc | throw (IO.userError "absent log dir")
  let link := dir / "linked"
  let status ← IO.Process.output {
    cmd := "/usr/bin/ln", args := #["-s","--",dir.toString,link.toString], inheritEnv := false }
  unless status.exitCode == 0 do throw (IO.userError status.stderr)
  let .failed why ← PeerFailure.publish link "2026-12-21T01_30_01_005Z" doc |
    throw (IO.userError "linked report")
  unless why.contains "ELOOP" && (← dir.readDir).size == 2 do throw (IO.userError "linked directory")
  let saved := PeerReport.failure cfg "could not resolve" true draft (.saved file)
  let failed := PeerReport.failure cfg "could not resolve" false draft (.failed reason)
  unless saved.exitCode == 1 && saved.errorCode == "ERESOLVE" && saved.stderr.contains "\x1b" &&
      saved.stdout.contains file && saved.stdout.contains "--no-strict-peer-deps" &&
      saved.errorDetails.length == 4 && failed.errorDetails.length == 3 &&
      failed.stderr.contains "EEXIST" && !failed.stdout.contains file &&
      !failed.stdout.contains "--no-strict-peer-deps" do throw (IO.userError "report publication")

private def directoryErrors : IO Unit := IO.FS.withTempDir fun root => do
  let file := root / "occupied"
  let child := file / "logs"
  let regular := root / "valid" / "logs"
  IO.FS.writeFile file "keep"
  for dir in [root, regular, regular] do
    unless (← Vnpm.Runtime.Trace.ensureDirectory dir).isNone && (← dir.isDir) do
      throw (IO.userError "mkdir existing or nested directory")
  for (path, code) in [(file, "EEXIST"), (child, "ENOTDIR")] do
    let some err ← Vnpm.Runtime.Trace.ensureDirectory path | throw (IO.userError "mkdir conflict")
    let some reason := fileIssue? err | throw (IO.userError ("unknown mkdir failure " ++ err.toString))
    let [ev] := failureLog .cache path.toString (some err) | throw (IO.userError "missing failure")
    unless reason.code == code && ev.key == "cache" && ev.level == .verbose &&
        ev.body.endsWith (reason.message "mkdir" path.toString) do
      throw (IO.userError "mkdir diagnostic")
    let [log] := cleanupFailure true path.toString err | throw (IO.userError "missing cleanup")
    unless (cleanupFailure false path.toString err).isEmpty &&
        !(record 0 log).contains "\x1b" && (log.styled.getD "").contains "\x1b" do
      throw (IO.userError "colored diagnostic persisted in log file")
  unless (← IO.FS.readFile file) == "keep" && (failureLog .directory "" none).isEmpty do
    throw (IO.userError "unexpected mkdir side effect")

-- test/lib/cli/entry.js "non-ascii dash". Inspect parsed argv so values
-- consumed by an option are kept distinct from words after the terminator.
private def dashDiagnostics (cfg : Layers) : IO Unit := do
  let inspect : List String → IO (Option Event) := fun raw => do
    let .ok (args, words) := Argv.parseTraced raw | throw (IO.userError "dash test parser")
    return dashEvent? args words
  let odd := "\u2010not-a-dash"
  let some issue ← inspect ["scope", odd] | throw (IO.userError "missing dash diagnostic")
  unless terminal cfg issue ==
      "npm error arg Argument starts with non-ascii dash, this is probably invalid: \u2010not-a-dash\n" do
    throw (IO.userError "dash diagnostic spelling")
  for code in [0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x2212, 0xfe58, 0xfe63, 0xff0d] do
    let word := String.singleton (Char.ofNat code)
    let some ev ← inspect ["root", "--scope", odd, "--", word, "a" ++ odd, word] |
      throw (IO.userError "missing dash after terminator")
    unless ev.level == .error && ev.key == "arg" && ev.body == dashMessage ++ word ++ ", " ++ word do
      throw (IO.userError "dash order or multiplicity")
  for raw in [[odd], ["", odd], ["root", "--scope", odd], ["--version", "root", odd],
      ["root", "--versions", odd], ["root", "--", "", "--", "\u200f", "\u2016", "a" ++ odd]] do
    unless (← inspect raw).isNone do throw (IO.userError "spurious dash diagnostic")
  for raw in [["token", odd], ["root", "--otp=demo", odd], ["root", odd ++ "-password"]] do
    let some ev ← inspect raw | throw (IO.userError "private dash not reported")
    unless ev.body == dashMessage ++ "***" do throw (IO.userError "private dash value leaked")

-- test/lib/npm.js "debug log" > "writes log file". The native writer
-- flushes the startup events and appends the final batch to the same file.
private def debugRecords : IO Unit := IO.FS.withTempDir fun dir => do
  let id := "2026-12-21T01_30_01_004Z"
  let dest ← Vnpm.Runtime.Trace.reserve dir id true
  let file := dir / (id ++ "-debug-0.log")
  let before := [event .silly "test" "before load"]
  let after := [event .silly "test" "after load", event .silly "test" "hello\x00world"]
  unless dest.handle.isSome && file? dest.target == some file.toString &&
      (← Vnpm.Runtime.Trace.writeRecords dest 0 before) &&
      (← Vnpm.Runtime.Trace.writeRecords dest before.length after) do
    throw (IO.userError "debug batches were not written")
  unless (← dir.readDir).size == 1 && (← IO.FS.readFile file) ==
      "0 silly test before load\n1 silly test after load\n2 silly test hello^@world\n" do
    throw (IO.userError "debug file count, ordering or NUL escaping")

private def usageTrace : IO Unit := do
  let base := ({} : Layers).set .defaults (defaults default)
  let cfg := base.set .cli {bindings := [("usage", .flag true), ("scope", .text "foo")]}
  let loaded : Loaded := {ctx := default, config := cfg, paths := ⟨"/test", "/prefix"⟩}
  let activity := fun (loaded : Loaded) (args : Argv) =>
    Vnpm.Runtime.Trace.usage loaded args (args.command.head?.bind resolve?)
  for positional in [["ls"], ["trust"], ["trust", "github"]] do
    unless activity loaded {positional} == .display do
      throw (IO.userError "usage should return before the command timer")
  let conflict := cfg.set .cli {bindings := [("usage", .flag true), ("workspaces", .flag false),
    ("workspace", .text "a")]}
  unless activity loaded {positional := ["unknown-command"]} == .rejected &&
      activity loaded {positional := ["trust", "unknown"]} == .rejected &&
      activity {loaded with config := conflict} {positional := ["ls"]} == .rejected do
    throw (IO.userError "invalid usage must retain error handling")
  let raw := ["install", "or", "whatever", "--versions", "--json"]
  let .ok (args, words) := Argv.parseTraced raw | throw (IO.userError "version argv")
  unless activity loaded args == .execute && args.command == ["version"] &&
      arguments args.positional words == ⟨"npm install or whatever", raw⟩ &&
      arguments ["ls"] ["ls"] == ⟨"npm ls", ["ls"]⟩ do
    throw (IO.userError "version dispatch and original log title")

def run : IO Unit := do
  directoryErrors
  debugRecords
  usageTrace
  let cfg := ({} : Layers).set .defaults { bindings := [("heading",.text "npm"),
    ("logs-max",.number 10),("loglevel",.text "verbose")] }
  dashDiagnostics cfg
  -- lib/utils/display.js LEVEL_OPTIONS and config set emitted records.
  let quiet := cfg.set .user {bindings := [("loglevel",Value.array [.str "silent"])]}
  let noisy := cfg.set .user {bindings := [("loglevel",Value.array [.arr [.str "verbose"]])]}
  unless displayLevel quiet == "silent" && quiet.string "loglevel" == "" &&
      terminal quiet (event .error "a" "b") == "" &&
      displayLevel noisy == "verbose" && terminal noisy (event .info "config" "ok") == "npm info config ok\n" do
    throw (IO.userError "raw array display and strict string mode")
  let words := ["config","set","fund=true","color=false"]
  unless arguments words words == ⟨"npm config set fund=true color=false",words⟩ &&
      (settingEvent ("color","false")).map (terminal cfg) ==
        some "npm info config set \"color\" \"false\"\n" do
    throw (IO.userError "literal assignments")
  for (key,value) in [("tag","custom"),("color","custom"),("unknown","false"),("message","true")] do
    let mixed := words ++ [key ++ "=" ++ value]
    unless arguments mixed mixed == hidden && (settingEvent (key,value)).isNone do
      throw (IO.userError "free-form assignment reached the trace")
  unless arguments words (words ++ ["unrecognized"]) == hidden &&
      arguments ["config","set","color","false"] ["config","set","color","false"] == hidden do
    throw (IO.userError "ambiguous config assignment")
  unless insertTiming "日志\n结束\n" "日志\n".length "计时\n" == "日志\n计时\n结束\n" &&
      insertTiming "msg" 0 "t" == "tmsg" && insertTiming "msg" 4 "t" == "msgt" do
    throw (IO.userError "command output, timing, exit message order")
  -- lib/npm.js load creates the cache independently of the log limit.
  let baseCfg := cfg.set .user {bindings := [("cache",.text "/selected")]}
  let loaded : Loaded := {ctx := default, config := baseCfg, paths := ⟨"/test","/prefix"⟩}
  for limit in [-1,0,1,10] do
    let policy := baseCfg.set .env {bindings := [("logs-max",.number (.fromInt limit))]}
    let current := {loaded with config := policy}
    unless cachePath? current {} == some "/selected" &&
        cachePath? current {options := [("versions",.flag true)]} == some "/selected" &&
        (cachePath? current {options := [("version",.flag true)]}).isNone do
      throw (IO.userError "cache creation depends on log limit")
  for src in priority do
    let policy := baseCfg.set src {bindings := [("extension-file",.text "test"),("cache",.text "/choice")]}
    let current := {loaded with config := policy}
    unless (cachePath? current {}).isSome == [Source.cli,.project,.defaults].contains src do
      throw (IO.userError "early extension check missed the cache plan")
  let blocked := {loaded with config := {baseCfg with flattenFailure := some "bad template"}}
  unless (cachePath? blocked {}).isNone do
    throw (IO.userError "created a cache before display setup")

  for key in ["editor","node-options","node-gyp"] do
    let env := baseCfg.set .user {bindings := [(key,.record true [])]}
    let early := {blocked with exportConfig := env}
    let later := {early with exportConfig := env.set .cli {bindings := [(key,.text "normal")]}}
    unless setupFailure early == some (.plain Validation.conversionError) &&
        setupFailure later == some (.plain "bad template") && (cachePath? early {}).isNone do
      throw (IO.userError s!"effective source for {key} before display")
  reports cfg
  for (raw,words) in [(["token","revoke","demo"],["token","revoke","demo"]),
    (["set","key","demo"],["set","key","demo"]), (["profile"],["profile"]),
    (["get","tag"],["--otp","demo"]), (["prefix"],["--//host/:_authToken","demo"]),
    (["run","foo","--","--password=demo"],["--password=demo"]),
    (["view","https://a:demo@host"],[]), ([],["--registry","https://host/?key=demo"])] do
    unless arguments raw words == hidden do throw (IO.userError "unredacted arguments")
  let clean := arguments ["get","tag"] ["get","tag","--global"]
  unless clean.title == "npm get tag" &&
      String.join ((title clean).map (terminal cfg)) ==
      "npm verbose title npm get tag\nnpm verbose argv \"get\" \"tag\" \"--global\"\n" do
    throw (IO.userError "verbose args")
  let base := "2026-12-21T01_30_01_004Z-debug"
  let now := base ++ "-0.log"
  let prior := "2026-12-20T01_30_01_004Z-debug.log"
  let later := "2026-12-20T01_30_01_008Z-debug-24.log"
  let other := ["a" ++ now, now ++ ".save", base ++ "-.log", base ++ "-a.log",
    "/tmp/" ++ now, base ++ "-2.other", base ++ "X.log", "log"]
  unless !other.any logName && retire (some now) 1 (later :: now :: prior :: other) == [prior] &&
      retire none 0 [later,prior] == [prior,later] do throw (IO.userError "rotation")
  unless !trustedForCleanup (cfg.set .project {bindings := [("globalconfig",.text "/tmp/foo")]}) &&
      trustedForCleanup cfg do throw (IO.userError "project log paths")
  for (n,limit) in [((-5 : Int),0),(0,0),(1,1),(11,11)] do
    let options := cfg.set .cli { bindings := [("logs-max",.number n)] }
    unless limit? options == some limit do throw (IO.userError "retention")
  unless limit? (cfg.set .cli {bindings := [("logs-max",.number ⟨15,1⟩)]}) == some 2 do
    throw (IO.userError "fractional retention")
  -- lib/utils/log-file.js compares the raw limit, logs the non-integral
  -- difference and removes a bounded prefix of the sorted candidates.
  let files := [now,prior,later,"untouched"]
  let bad := LogLimit.ofValue (.text "bad")
  unless !bad.enabled && !bad.nonpositive && rotation bad (some now) files == some ("NaN",[]) &&
      rotation (.finite ⟨-12,1⟩) (some now) files == some ("3.2",[prior,later]) &&
      rotation (.finite ⟨12,1⟩) (some now) files == some ("0.8",[]) &&
      rotation (.finite ⟨5,1⟩) (some now) files == some ("1.5",[prior]) &&
      rotation .unlimited (some now) files == none &&
      rotation .invalid (some now) files == none &&
      rotation .negativeInfinity (some now) files == some ("Infinity",[prior,later]) do
    throw (IO.userError "unvalidated limit or fractional rotation")
  unless limit? (cfg.set .cli {bindings := [("logs-max",.number ⟨-12,1⟩)]}) == some 0 &&
      (LogLimit.ofValue (.sequence [some (.str "2")])).retained == some 2 &&
      (LogLimit.ofValue (.sequence [some (.str "1"),some (.str "2")])) == .nan do
    throw (IO.userError "raw array and negative limits")
  unless record 5 (event .error "" "failed\n\nwhy") ==
      "5 error failed\n5 error\n5 error why\n" do throw (IO.userError "log records")
  unless exitLog {cfg with logTarget := some (.file now)} ==
      "npm error A complete log of this run can be found in: " ++ now ++ "\n" do
    throw (IO.userError "log footer")

end Tests.Trace
