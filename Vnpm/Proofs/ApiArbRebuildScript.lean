import Vnpm.Api.ArbRebuildScript
import Vnpm.Proofs.ApiArbIdealTasks

namespace Vnpm.Api.ArbRebuildScript
open ArbDecision Lifecycle

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "removed" || (read "link" && read "stored")) := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any]

theorem removed_short (read : String → Bool) (h : read "removed") :
    skip.trace read = ["removed"] ∧ follow read (rules.get "skip") = .bool true := by
  simp [skip,anyOf,alternatives,requireAll,Tree.trace,h,wire_skip]

theorem wire_stdio (read : String → Bool) :
    follow read (rules.get "stdio") = .str (if read "foreground" then "inherit" else "pipe") := by
  change follow read (stdio.encode id Json.str) = _
  cases h : read "foreground" <;> simp [stdio,Tree.encode,follow,h]

theorem wire_workers (read : String → Bool) :
    follow read (rules.get "workers") = (if read "foreground" then .num 1 else .null) := by
  change follow read (workers.encode id id) = _
  cases h : read "foreground" <;> simp [workers,Tree.encode,follow,h]

theorem foreground_serial (read : String → Bool) (h : read "foreground") (length slots : Nat)
    (work : 0 < length) (got : follow read (rules.get "workers") = .num slots) :
    ArbIdealTasks.initial slots length = 1 := by
  rw [wire_workers, ite_eq_left h] at got
  have eq : 1 = slots := congrArg (fun j : Json => match j with
    | .num ⟨.ofNat n,_⟩ => n
    | _ => 0) got
  exact ArbIdealTasks.single_slot slots length (by omega) work

theorem wire_flags (f : Graph.Flags) :
    plan (.arr [.bool f.optional,.bool f.dev,.bool f.peer,.bool f.devOptional]) =
      .ok (.obj ((Build.scriptFlags f).map (fun (k,v) => (k,Json.str v)))) := by rfl

theorem dev_optional (f : Graph.Flags) :
    (flags f).get "npm_package_dev_optional" = .str "1" ↔
      f.devOptional ∧ f.dev = false ∧ f.optional = false := by
  change Json.str (if f.devOptional && !f.dev && !f.optional then "1" else "") = .str "1" ↔ _
  cases f.devOptional <;> cases f.dev <;> cases f.optional <;> simp

theorem cli_suffix (x : Build.Item) (nodePath : String) (isolated : Bool) :
    ∃ leading, Build.env x nodePath isolated = leading ++ Build.scriptFlags x.flags := by
  unfold Build.env
  cases h : x.target.inStore <;> simp [h]
  · exact ⟨[_,_],rfl⟩
  · exact ⟨[_,_,_],rfl⟩

end Vnpm.Api.ArbRebuildScript
