import Vnpm.Api.ArbIdealQueue
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealQueue
open ArbDecision

theorem wire_problem (read : String → Bool) :
    follow read (rules.get "problem") = .bool
      (!(read "peerOptional" && read "readOnly" && read "unchanged") &&
        (read "missing" || read "invalid")) := by
  change follow read (problem.encode id Json.bool) = _
  rw [ArbEdge.follow_correct problem id Json.bool read (by intro; rfl)]
  change Json.bool (problem.run read) = _
  simp [problem,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run,Bool.and_assoc]

theorem untouched (read : String → Bool) (opt : read "peerOptional")
    (saving : read "readOnly") (steady : read "unchanged") :
    problem.trace read = ["peerOptional","readOnly","unchanged"] ∧
    follow read (rules.get "problem") = .bool false := by
  simp [problem,requireAll,Tree.trace,wire_problem,opt,saving,steady]

theorem missing_normal (read : String → Bool) (regular : read "peerOptional" = false)
    (missing : read "missing") :
    problem.trace read = ["peerOptional","missing"] ∧ follow read (rules.get "problem") = .bool true := by
  simp [problem,anyOf,alternatives,requireAll,Tree.trace,wire_problem,regular,missing]

def edgeFacts (s : Resolver.Settings) (e : Graph.Edge) : String → Bool
  | "peerOptional" => e.kind == .peerOptional
  | "readOnly" => !s.save
  | "unchanged" => !s.requested
  | "missing" => e.dest.isNone
  | "invalid" => e.problem.isSome
  | _ => false

theorem cli_seed (s : Resolver.Settings) (e : Graph.Edge) :
    follow (edgeFacts s e) (rules.get "problem") =
      .bool (!s.ignoreOptionalPeer e && (e.dest.isNone || e.problem.isSome)) := by
  rw [wire_problem]
  rfl

theorem on_insert (read : String → Bool) :
    follow read (rules.get "insert") = .str (if read "present" then "skip" else "append") := by
  change follow read (insert.encode id Json.str) = _
  rw [ArbEdge.follow_correct insert id Json.str read (by intro; rfl)]
  simp [insert,Tree.run]

theorem on_take (read : String → Bool) :
    follow read (rules.get "take") = .str (if read "sorted" then "shift" else "sort") := by
  change follow read (take.encode id Json.str) = _
  rw [ArbEdge.follow_correct take id Json.str read (by intro; rfl)]
  simp [take,Tree.run]

theorem compare_step (read : String → Bool) :
    follow read (rules.get "priority") = .str
      (if read "shallower" then "first" else if read "deeper" then "last" else "path") := by
  change follow read (priority.encode id Json.str) = _
  rw [ArbEdge.follow_correct priority id Json.str read (by intro; rfl)]
  simp [priority,Tree.run]

def compareDepth (x y : Nat) : String → Bool
  | "shallower" => x < y
  | "deeper" => x > y
  | _ => false

theorem path_iff (x y : Nat) :
    follow (compareDepth x y) (rules.get "priority") = .str "path" ↔ x = y := by
  simp [compare_step,compareDepth]
  split <;> simp_all
  all_goals omega

theorem first_iff (x y : Nat) :
    follow (compareDepth x y) (rules.get "priority") = .str "first" ↔ x < y := by
  simp [compare_step,compareDepth]
  split <;> simp_all

theorem last_iff (x y : Nat) :
    follow (compareDepth x y) (rules.get "priority") = .str "last" ↔ y < x := by
  simp [compare_step,compareDepth]
  split <;> simp_all
  all_goals omega

theorem cli_order (t : Graph.Tree) (a b : Graph.Node) :
    let action := follow (compareDepth (Resolver.depth t a) (Resolver.depth t b)) (rules.get "priority")
    Resolver.before t a b = true ↔
      action = .str "first" ∨ (action = .str "path" ∧ Collate.le (Collate.key a.path) (Collate.key b.path)) := by
  intro action
  dsimp only [action]
  rw [first_iff,path_iff]
  simp [Resolver.before]
  split <;> simp_all

end Vnpm.Api.ArbIdealQueue
