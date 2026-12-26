import Vnpm.CLI.TraceError
import Vnpm.Commands.Config
import Vnpm.Runtime.Trace

namespace Vnpm.CLI.Trace

open Config

theorem dash_event_iff (args : Argv) (cooked : List String) :
    (dashEvent? args cooked).isSome = true ↔
      args.isVersion = false ∧ (args.command.head?.getD "").isEmpty = false ∧
      ∃ word ∈ args.command.tail, ∃ c : Char, word.front? = some c ∧
        ((0x2010 ≤ c.toNat ∧ c.toNat ≤ 0x2015) ∨ c.toNat = 0x2212 ∨
         c.toNat = 0xfe58 ∨ c.toNat = 0xfe63 ∨ c.toNat = 0xff0d) := by
  simp [dashEvent?, dashWords, List.filter_eq_nil_iff]
  simp [nonAsciiDash, Option.any_eq_true]

theorem dash_private (args : Argv) (cooked : List String) (ev : Event)
    (secret : privateArgs args.positional cooked = true)
    (found : dashEvent? args cooked = some ev) :
    ev = event .error "arg" (dashMessage ++ "***") := by
  unfold dashEvent? at found
  split at found <;> simp_all

theorem versions_no_dash (args : Argv) (cooked : List String)
    (h : args.options.lookup "versions" = some (.flag true)) :
    dashEvent? args cooked = none := by
  simp [dashEvent?, dashWords, Argv.command, h]

theorem cooked_private (remain cooked : List String) (word : String)
    (mem : word ∈ cooked) (key : sensitive word = true) :
    arguments remain cooked = hidden := by
  have found : cooked.any sensitive = true := List.any_eq_true.mpr ⟨word, mem, key⟩
  simp [arguments, privateArgs, found]

theorem positional_private (remain cooked : List String) (word : String)
    (mem : word ∈ remain) (key : sensitive word = true) :
    arguments remain cooked = hidden := by
  have found : remain.any sensitive = true := List.any_eq_true.mpr ⟨word, mem, key⟩
  simp [arguments, privateArgs, found]

/-- Arbitrary values in either representation cannot affect either the title
    or the timing file when the selected command takes credentials. -/
theorem command_private (remain cooked : List String)
    (key : privateCommand (remain.head?.bind resolve?) = true) :
    arguments remain cooked = hidden := by
  simp [arguments, privateArgs, key]

theorem otp_private (pre post remain : List String) :
    arguments remain (pre ++ "--otp" :: post) = hidden :=
  cooked_private _ _ "--otp" (by simp) (by decide)

theorem timing_private (cfg : Layers) (id : String) (events : List Event)
    (pre post remain : List String) :
    timingFile cfg id (arguments remain (pre ++ "--otp" :: post)) events =
      timingFile cfg id hidden events := by rw [otp_private]

theorem insert_at_boundary (before after timing : String) :
    insertTiming (before ++ after) before.length timing = before ++ timing ++ after := by
  apply String.toList_injective
  simp only [insertTiming]
  split
  · rename_i empty
    have h : before = "" := by simpa using empty
    simp [h]
  · simp [String.toList_copy_take,String.toList_copy_drop,← String.length_toList]

theorem no_timer_preserves (body : String) (start : Nat) : insertTiming body start "" = body := by
  apply String.toList_injective
  simp only [insertTiming]
  split <;> simp [String.toList_copy_take,String.toList_copy_drop]

theorem edit_before_timing (r : Result) (edits : List (String × String)) (messages timing : String) :
    let notified := ConfigCommand.withEditMessages r edits messages
    insertTiming notified.stderr notified.beforeTiming timing = messages ++ timing ++ r.stderr ∧
      notified.exitCode = r.exitCode ∧ notified.stdout = r.stdout ∧ notified.configEdits = edits := by
  simp [ConfigCommand.withEditMessages,insert_at_boundary]

theorem setting_domain (key value : String) (event : Event)
    (shown : settingEvent (key,value) = some event) :
    sensitive key = false ∧ sensitive value = false ∧
      (((kinds.lookup key).any Kind.boolean ∧ (value = "true" ∨ value = "false")) ∨
       ∃ options, domains.lookup key = some options ∧ value ∈ options) := by
  unfold settingEvent at shown
  split at shown
  · rename_i safe
    simpa [finiteSetting,Option.any_eq_true,and_assoc] using safe
  · contradiction

theorem public_set_words (args cooked : List String)
    (shown : privateArgs ("config" :: "set" :: args) cooked = false) :
    cooked = "config" :: "set" :: args ∧ ∀ word ∈ args, settingWord word = true := by
  have config : resolve? "config" = some "config" := by decide
  simp [privateArgs,config,listedSettings,List.all_eq_true] at shown
  grind

theorem mixed_set_hidden (args cooked : List String) (word : String)
    (member : word ∈ args) (unknown : settingWord word = false) :
    arguments ("config" :: "set" :: args) cooked = hidden := by
  cases h : privateArgs ("config" :: "set" :: args) cooked with
  | true => simp [arguments,h]
  | false =>
    have valid := (public_set_words _ _ h).2 _ member
    simp [unknown] at valid

theorem display_value (cfg : Layers) (v : Value) (found : cfg.get "loglevel" = some v) :
    displayLevel cfg = v.render := by
  cases v <;> simp [displayLevel,Layers.string,found,Value.render]

theorem display_singleton (cfg : Layers) (mode : String)
    (found : cfg.get "loglevel" = some (.array [.str mode])) :
    displayLevel cfg = mode ∧ cfg.string "loglevel" = "" := by
  rw [display_value cfg _ found]
  simp [Layers.string,found,Value.array,Value.render,Value.jsonItems,Inspect.asString]

theorem verbose_iff (cfg : Layers) (timing : Bool) :
    visible (displayLevel cfg) timing .verbose = true ↔
      displayLevel cfg = "verbose" ∨ displayLevel cfg = "silly" := by
  simp [visible]
  grind

theorem silent_array (cfg : Layers) (ev : Event)
    (found : cfg.get "loglevel" = some (.array [.str "silent"])) :
    terminal cfg ev = "" ∧ cfg.string "loglevel" ≠ "silent" := by
  obtain ⟨mode,raw⟩ := display_singleton cfg _ found
  simp [terminal,visible,mode,raw]

theorem silent (cfg : Layers) (mode : cfg.string "loglevel" = "silent") (ev : Event) :
    terminal cfg ev = "" := by
  simp [terminal, visible, displayLevel, mode]

theorem timing_off (cfg : Layers) (off : cfg.flag "timing" = false)
    (key : String) (a b : Nat) : terminal cfg (timed key a b) = "" := by
  simp [terminal, visible, timed, off]

theorem elapsed_exact (key : String) (start stop : Nat) (le : start ≤ stop) :
    (timed key start stop).elapsed.map (start + ·) = some stop := by
  simp [timed, Nat.add_sub_of_le le]

theorem retire_safe {current : Option String} {names : List String} {limit : Nat}
    {file : String} (del : file ∈ retire current limit names) :
    file ∈ names ∧ some file ≠ current ∧ logName file = true := by
  have mem : file ∈ candidates current names := List.mem_of_mem_take del
  simpa [candidates] using mem

theorem current_retained (current : String) (names : List String) (limit : Nat) :
    current ∉ retire (some current) limit names := fun h => (retire_safe h).2.1 rfl

theorem retained_count (current : Option String) (limit : Nat) (names : List String) :
    (candidates current names).length - (retire current limit names).length =
      min limit (candidates current names).length := by
  rw [retire, List.length_take]
  omega

theorem project_blocks_rotation (cfg : Layers) (key : String) (v : Value)
    (key_mem : key ∈ ["logs-dir","logs-max","cache","userconfig","globalconfig","prefix"])
    (set : cfg.read .project key = some v) : trustedForCleanup cfg = false := by
  cases h : trustedForCleanup cfg with
  | false => rfl
  | true =>
    have absent := List.all_eq_true.mp h key key_mem
    simp [set] at absent

theorem preserve_log (cfg : Layers) (src : Source) (layer : Layer) :
    (cfg.set src layer).logTarget = cfg.logTarget := rfl

theorem cachePath_iff (loaded : Runtime.Loaded) (args : Argv) (path : String) :
    cachePath? loaded args = some path ↔
      setupFailure loaded = none ∧ args.isVersion = false ∧
      misplacedExtension loaded.config = none ∧ loaded.config.string "cache" = path := by
  simp [cachePath?]
  grind

theorem cachePath_version (loaded : Runtime.Loaded) (args : Argv)
    (version : args.isVersion = true) : cachePath? loaded args = none := by
  simp [cachePath?,version]

theorem cachePath_flatten (loaded : Runtime.Loaded) (args : Argv) (msg : String)
    (failed : loaded.config.flattenFailure = some msg) : cachePath? loaded args = none := by
  simp [cachePath?,setupFailure_flatten loaded msg failed]

theorem cachePath_extension (loaded : Runtime.Loaded) (args : Argv) (src : Source) (v : Value)
    (atKey : loaded.config.find "extension-file" = some (src,v)) (specified : v ≠ .null)
    (disallowed : src ∉ [Source.cli,.project,.defaults]) : cachePath? loaded args = none := by
  have blocked : misplacedExtension loaded.config = some src := by
    cases src <;> simp_all [misplacedExtension,guard] <;> rfl
  simp [cachePath?,blocked]

theorem failure_in_log (step : LogStep) (path : String) (err : Option IO.Error) (ev : Event) :
    ev ∈ failureLog step path err ↔
      ∃ cause, err = some cause ∧ ev = step.failure path cause := by
  cases err <;> simp [failureLog]

theorem failure_detail (step : LogStep) (path : String) (err : IO.Error)
    (issue : FileIssue) (mapped : fileIssue? err = some issue) :
    (step.failure path err).body =
      match step with
      | .cache => "could not create cache: " ++ issue.message "mkdir" path
      | .directory => "could not create logs-dir: " ++ issue.message "mkdir" path
      | .openFile => "could not be created: " ++ issue.message "open" path := by
  cases step <;> simp [LogStep.failure, event, fileMessage, mapped]

theorem failure_hidden (cfg : Layers) (step : LogStep) (path : String) (err : IO.Error)
    (quiet : displayLevel cfg ≠ "verbose") (low : displayLevel cfg ≠ "silly") :
    terminal cfg (step.failure path err) = "" := by
  cases step <;> simp [terminal, LogStep.failure, event, visible, quiet, low]

theorem failures_preserve_timers (cfg : Layers) (id : String) (args : Arguments)
    (left right : List Event) (step : LogStep) (path : String) (err : Option IO.Error) :
    timingFile cfg id args (left ++ failureLog step path err ++ right) =
      timingFile cfg id args (left ++ right) := by
  cases err <;> cases step <;> simp [timingFile, failureLog, LogStep.failure, event]

theorem cleanup_no_warning (enabled : Bool) (path : String) (err : IO.Error) :
    cleanupFailure enabled path err = [] ↔ enabled = false := by
  cases enabled <;> simp [cleanupFailure]
  split <;> simp

theorem cleanup_record (path : String) (err : IO.Error)
    (issue : FileIssue) (mapped : fileIssue? err = some issue) (index : Nat) :
    (cleanupFailure true path err).map (record index) =
      [format (toString index ++ " verbose") "logfile" (issue.scandir path false)] := by
  simp [cleanupFailure, mapped, record, event, Level.name, String.append_assoc]

theorem record_styling (index : Nat) (ev : Event) (styled : Option String) :
    record index {ev with styled} = record index ev := rfl

theorem no_color_styling (cfg : Layers) (ev : Event) (styled : Option String)
    (plain : cfg.logColor = false) : terminal cfg {ev with styled} = terminal cfg ev := by
  simp [terminal, plain, Event.decorate]

end Vnpm.CLI.Trace

namespace Vnpm.Runtime.Trace

open Config CLI CLI.Trace

theorem versions_execute (loaded : Loaded) (args : Argv)
    (flag : args.options.lookup "versions" = some (.flag true)) :
    args.command = ["version"] ∧ usage loaded args (args.command.head?.bind resolve?) = .execute := by
  simp [usage, Argv.command, requestsUsage, flag]

theorem display_validated (loaded : Loaded) (args : Argv) (cmd : Option String)
    (shown : usage loaded args cmd = .display) :
    loaded.config.flag "usage" = true ∧ args.options.lookup "versions" ≠ some (.flag true) ∧
    ∃ name doc cfg, cmd = some name ∧ lookupDoc? "" name = some doc ∧
      (validateCommand loaded doc).2 = .ok cfg ∧ workspaceConflict? cfg = none := by
  simp only [usage, Id.run] at shown
  split at shown
  · contradiction
  rename_i request
  simp [requestsUsage] at request
  split at shown
  · rename_i doc found
    split at shown
    · rename_i cfg validated
      split at shown
      · contradiction
      rename_i ready
      cases cmd with
      | none => simp at found
      | some name =>
        exact ⟨request.1, request.2, name, doc, cfg, rfl, found, validated, by simpa using ready⟩
    · contradiction
  · contradiction

end Vnpm.Runtime.Trace
