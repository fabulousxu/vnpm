import Vnpm.CLI.Dispatch
import Vnpm.Runtime.Trace

namespace Vnpm.Config

theorem replace_found (bindings : Bindings) (key : String) (old value : Value)
    (found : bindings.lookup key = some old) :
    (Layer.replace {bindings} key value).bindings.lookup key = some value := by
  induction bindings with
  | nil => simp at found
  | cons p rest ih =>
    obtain ⟨k,v⟩ := p
    by_cases eq : key = k
    · subst k
      simp [Layer.replace]
    · have no : (key == k) = false := by simp [eq]
      simp [Layer.replace,List.lookup,no] at found ⊢
      simpa [Layer.replace] using ih found

theorem first_assignment (base layer : Layer) (key : String) (value : Value)
    (ready : base.unassigned key = true) (read : layer.bindings.lookup key = some value) :
    (assignPath base layer key).1.bindings.lookup key = some value ∧
    (assignPath base layer key).1.unassigned key = false ∧
    ∀ pair ∈ (assignPath base layer key).2.bindings, pair.1 ≠ key := by
  have old : base.bindings.lookup key = some .null :=
    eq_of_beq (Bool.and_eq_true_iff.mp ready).1
  simp only [assignPath,read,ready,ite_true]
  refine ⟨replace_found _ key .null value old, ?_, ?_⟩
  · simp [Layer.unassigned]
  · intro pair h
    exact of_decide_eq_true (by simpa using (List.mem_filter.mp h).2)

theorem later_assignment (base later : Layer) (key : String)
    (frozen : key ∈ base.fixedPaths) : assignPath base later key = (base, later) := by
  cases h : later.bindings.lookup key <;> simp [assignPath,h,Layer.unassigned,frozen]

theorem computed_path (cfg : Layers) (dir name : String)
    (read : cfg.get "prefix" = some (.text dir)) :
    prefixFile cfg name = .ok (Path.systemAbsolute dir name) := by
  simp [prefixFile,read]

theorem nonpath_prefix (cfg : Layers) (v : Value) (name : String)
    (read : cfg.get "prefix" = some v) (bad : ∀ s, v ≠ .text s) :
    prefixFile cfg name = .error (.pathType "paths[0]" v) := by
  cases v <;> simp [prefixFile,read] <;> first | rfl | exact False.elim (bad _ rfl)

end Vnpm.Config

namespace Vnpm.Runtime

open Config

theorem file_argument_iff (v : Value) (name : String) :
    fileArgument v = .ok (.path name) ↔ v = .text name := by
  cases h : v.noPrimitive <;> cases v <;> simp [fileArgument,h]

theorem file_argument_section (rows : Json.Fields) :
    fileArgument (.record true rows) = .error Validation.conversionError := by
  rfl

theorem file_argument_array (xs : List (Option Json)) :
    fileArgument (.sequence xs) =
      if xs.any badStringSlot then .error Validation.conversionError
      else .ok (.unreadable (.sequence xs)) := by
  rfl

theorem file_argument_indexed (xs : List ArrayItem) (fields : Json.Fields)
    (member : ArrayItem.section fields ∈ xs) :
    fileArgument (.indexed xs) = .error Validation.conversionError := by
  have bad : (Value.indexed xs).noPrimitive := List.any_eq_true.mpr ⟨_,member,by simp [ArrayItem.hasSection]⟩
  simp [fileArgument,bad]

theorem distinct_arrays (xs ys : List (Option Json)) :
    sameRejected (.sequence xs) (.sequence ys) = false := by rfl

theorem same_booleans (a b : Bool) :
    sameRejected (.flag a) (.flag b) = true ↔ a = b := by
  cases a <;> cases b <;> decide

theorem computed_global (cfg : Layers) (dir : String)
    (dynamicPath : (cfg.atSource .defaults).unassigned "globalconfig" = true)
    (read : cfg.get "prefix" = some (.text dir)) :
    fileTarget cfg "globalconfig" = .ok (.path (Path.systemAbsolute dir "etc/npmrc")) := by
  simp [fileTarget,dynamicPath,computed_path cfg dir _ read]

theorem explicit_global (cfg : Layers) (v : Value)
    (fixed : "globalconfig" ∈ (cfg.atSource .defaults).fixedPaths)
    (read : cfg.get "globalconfig" = some v) :
    fileTarget cfg "globalconfig" = fileArgument v := by
  simp [fileTarget,Layer.unassigned,fixed,read]

theorem no_rejected_log_file (enabled : Bool) (v : Value) :
    CLI.Trace.file? (Trace.rejectedTarget enabled v) = none := by
  unfold Trace.rejectedTarget
  split <;> rfl

/-- Distinct local and global prefixes make the configuration selection
    observable on the command path, including a location=global setting. -/
theorem selected_prefix (loaded : Loaded)
    (distinct : loaded.paths.localPrefix ≠ loaded.paths.globalPrefix) :
    loaded.prefixPath = loaded.paths.globalPrefix ↔
      loaded.config.enabled "global" = true ∨ loaded.config.string "location" = "global" := by
  cases g : loaded.config.enabled "global" <;>
    simp [Loaded.prefixPath, Paths.base, Layers.isGlobal, g, distinct]

theorem local_bin (loaded : Loaded) (windows : Bool) (localMode : loaded.config.isGlobal = false) :
    loaded.binPath windows = Path.resolveOn windows (loaded.moduleDir windows) ".bin" := by
  simp [Loaded.binPath,Loaded.moduleDir,Paths.binFor,localMode]

theorem global_locations (loaded : Loaded) (globalMode : loaded.config.isGlobal = true) :
    loaded.binPath true = loaded.prefixPath ∧
    loaded.binPath false = Path.absolute loaded.prefixPath "bin" ∧
    loaded.moduleDir true = Path.resolveOn true loaded.prefixPath "node_modules" ∧
    loaded.moduleDir false = Path.absolute loaded.prefixPath "lib/node_modules" := by
  simp only [Loaded.binPath, Loaded.prefixPath, Loaded.moduleDir, globalMode]
  exact ⟨rfl,rfl,rfl,rfl⟩

end Vnpm.Runtime

namespace Vnpm.ConfigCommand

open Config

theorem empty_rejected (cfg : Layers) (layer : Layer) (v : Value)
    (bad : layer.rejectedPath = some v) : rejectedWrite cfg layer true = some {} := by
  simp [rejectedWrite,bad]

theorem nonempty_rejected (cfg : Layers) (layer : Layer) (v : Value)
    (bad : layer.rejectedPath = some v) :
    rejectedWrite cfg layer false =
      some (CLI.commandError cfg "ERR_INVALID_ARG_TYPE" (SetupIssue.pathType "path" v).message) := by
  simp [rejectedWrite,bad,SetupIssue.pathType]

end Vnpm.ConfigCommand

namespace Vnpm.CLI

open Config

theorem invalid_log_argument (cfg : Layers) (v : Value)
    (read : cfg.get "logs-dir" = some v) (on : v.truthy = true) (bad : ∀ s, v ≠ .text s) :
    invalidLogs? cfg = some v := by
  cases v <;> simp [invalidLogs?,read,on,guard] <;> first | rfl | exact False.elim (bad _ rfl)

theorem falsy_log_default (cfg : Layers) (v : Value)
    (read : cfg.get "logs-dir" = some v) (off : v.truthy = false) :
    invalidLogs? cfg = none := by simp [invalidLogs?,read,off,guard]

theorem rejected_log_stops (loaded : Runtime.Loaded) (args : Argv) (value : Value)
    (ready : setupFailure loaded = none) (cmd : args.isVersion = false)
    (ext : misplacedExtension loaded.config = none)
    (bad : invalidLogs? loaded.config = some value) :
    (prepare loaded args).action = .done (if LogLimit.read loaded.config == .invalid then
      commandError loaded.config "" Validation.conversionError
    else commandError loaded.config "ERR_INVALID_ARG_TYPE" (SetupIssue.pathType "paths[0]" value).message) := by
  cases h : (LogLimit.read loaded.config == .invalid) <;>
    simp only [prepare,ready,cmd,ext,bad,h] <;> rfl

end Vnpm.CLI
