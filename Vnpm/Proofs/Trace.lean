import Vnpm.CLI.TraceError

namespace Vnpm.CLI.Trace

open Config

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

theorem silent (cfg : Layers) (mode : cfg.string "loglevel" = "silent") (ev : Event) :
    terminal cfg ev = "" := by
  simp [terminal, visible, mode]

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
    (quiet : cfg.string "loglevel" ≠ "verbose") (low : cfg.string "loglevel" ≠ "silly") :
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
