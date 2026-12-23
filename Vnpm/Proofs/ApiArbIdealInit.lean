import Vnpm.Api.ArbIdealInit
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.IdealInput

namespace Vnpm.Api.ArbIdealInit
open ArbDecision Vnpm.Runtime Resolver

theorem source_choice (read : String → Bool) :
    follow read (rules.get "source") = .str
      (if read "global" then "global" else if read "disabled" || read "all" then "reset" else "virtual") := by
  change follow read (source.encode id Json.str) = _
  rw [ArbEdge.follow_correct source id Json.str read (by intro; rfl)]
  simp [source,Tree.run,ArbNodeFlags.alternatives_run]

theorem need_actual (read : String → Bool) :
    follow read (rules.get "actual") =
      .bool ((read "partial" && read "local" && read "absent") || (read "global" && read "named")) := by
  change follow read (actual.encode id Json.bool) = _
  simp [actual,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem do_not_recover (read : String → Bool) :
    follow read (rules.get "fatal") =
      .bool (read "json" || read "internal") := by
  change follow read (fatal.encode id Json.bool) = _
  simp [fatal,ArbNodeFlags.wire_any]

theorem root_choice (read : String → Bool) :
    follow read (rules.get "rootKind") = .str (if read "same" then "node" else "link") := by
  change follow read (rootKind.encode id Json.str) = _
  rw [ArbEdge.follow_correct rootKind id Json.str read (by intro; rfl)]
  simp [rootKind,Tree.run]

theorem adopted_version (read : String → Bool) :
    follow read (rules.get "version") = .str (if read "configured" then "configured" else "default") := by
  change follow read (version.encode id Json.str) = _
  rw [ArbEdge.follow_correct version id Json.str read (by intro; rfl)]
  simp [version,Tree.run]

theorem global_no_lock (read : String → Bool) (g : read "global") :
    source.trace read = ["global"] ∧ follow read (rules.get "source") = .str "global" := by
  simp [source,Tree.trace,source_choice,g]

theorem local_disabled (read : String → Bool) (loc : read "global" = false)
    (off : read "disabled") :
    source.trace read = ["global","disabled"] ∧ follow read (rules.get "source") = .str "reset" := by
  simp [source,Tree.trace,alternatives,requireAll,source_choice,loc,off]

theorem empty_reuse (read : String → Bool)
    (h : read "partial") (l : read "local") (m : read "absent") :
    actual.trace read = ["partial","local","absent"] ∧ follow read (rules.get "actual") = .bool true := by
  simp [actual,Tree.trace,anyOf,alternatives,requireAll,need_actual,h,l,m]

/-- The settings parser discards any update names when updating all. -/
def settings (o : IdealInput.Options) (c : Requests.Change) (disk : Bool) : String → Bool
  | "global" => o.graph.global
  | "disabled" => !o.useLock
  | "all" => c.updateAll
  | "partial" => !c.updateAll
  | "local" => !o.graph.global
  | "absent" => !disk
  | "named" => !c.updateAll && !c.update.isEmpty
  | _ => false

theorem consult_lock (o : IdealInput.Options) (c : Requests.Change) (disk : Bool) :
    follow (settings o c disk) (rules.get "source") = .str "virtual" ↔ IdealInput.considerLock o c := by
  rw [source_choice]
  cases g : o.graph.global <;> cases l : o.useLock <;> cases a : c.updateAll <;>
    simp [settings,IdealInput.considerLock,g,l,a]

theorem read_actual (o : IdealInput.Options) (c : Requests.Change) (disk : Bool) :
    follow (settings o c disk) (rules.get "actual") = .bool true ↔ IdealInput.source o c disk = .actual := by
  rw [need_actual]
  cases g : o.graph.global <;> cases a : c.updateAll <;> cases u : c.update.isEmpty <;>
    cases disk <;> simp [settings,IdealInput.source,g,a,u]
  all_goals split <;> simp

theorem loaded_virtual (o : IdealInput.Options) (c : Requests.Change) (disk : Bool) :
    IdealInput.source o c disk = .virtual ↔
      follow (settings o c disk) (rules.get "source") = .str "virtual" ∧ disk := by
  rw [consult_lock,IdealInput.virtual_iff]

theorem update_starts_empty (o : IdealInput.Options) (c : Requests.Change) (all : c.updateAll)
    (disk : Bool) :
    follow (settings o c disk) (rules.get "actual") = .bool false ∧
    follow (settings o c disk) (rules.get "source") ≠ .str "virtual" := by
  simp [need_actual,consult_lock,settings,IdealInput.considerLock,all]

end Vnpm.Api.ArbIdealInit
