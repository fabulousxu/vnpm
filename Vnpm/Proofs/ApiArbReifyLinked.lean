import Vnpm.Api.ArbReifyLinked
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifyLinked
open ArbDecision Lockfile.Hidden

theorem wire_exclude (read : String → Bool) :
    follow read (rules.get "exclude") =
      .bool (read "known" || read "absent" ||
        (read "link" && read "store" && read "missing") || (read "link" && read "mismatch")) := by
  change follow read (exclude.encode id Json.bool) = _
  simp [exclude,ArbNodeFlags.wire_any,Bool.or_assoc,Bool.and_assoc]

theorem wire_redirect (read : String → Bool) :
    follow read (rules.get "redirect") =
      .bool (read "link" && read "present") := by
  change follow read (redirect.encode id Json.bool) = _
  simp [redirect,ArbNodeFlags.wire_any]

theorem already_seen (read : String → Bool) (h : read "known") :
    exclude.trace read = ["known"] ∧ follow read (rules.get "exclude") = .bool true := by
  simp [exclude,anyOf,alternatives,requireAll,Tree.trace,h,wire_exclude]

theorem skip_missing_target (read : String → Bool) (link : read "link")
    (store : read "store") (missing : read "missing") :
    follow read (rules.get "exclude") = .bool true ∧ "mismatch" ∉ exclude.trace read := by
  cases a : read "known" <;> cases b : read "absent" <;>
    simp [wire_exclude,link,store,missing,exclude,anyOf,alternatives,requireAll,Tree.trace,a,b]

theorem ordinary (read : String → Bool) (plain : read "link" = false) :
    follow read (rules.get "exclude") = .bool (read "known" || read "absent") ∧
      follow read (rules.get "redirect") = .bool false := by
  simp [wire_exclude,wire_redirect,plain]

theorem cli_physical (e : Install.Isolated.Item) :
    follow (fun _ => e.kind != .undeclared) (rules.get "include") = .bool e.physical := by
  change follow _ (includeNode.encode id Json.bool) = _
  simp [includeNode,ArbNodeFlags.wire_any,Install.Isolated.Item.physical]

theorem recognized (loc parent : String)
    (h : store? (loc.replace "\\" "/") = some parent) : plan (.str loc) = .ok (.str parent) := by
  simp [plan,container,h]

theorem missing (loc : String) (h : store? (loc.replace "\\" "/") = none) :
    plan (.str loc) = .ok .null := by simp [plan,container,h]

theorem take_first (parts : Array String) (i : Nat) (previous : Option Nat)
    (hit : parts[i]? = some "node_modules") :
    step parts (true,previous) i = (false,some i) := by
  simp [step,hit]

theorem preserve_until_match (parts : Array String) (i : Nat) (state : Bool × Option Nat)
    (other : parts[i]? ≠ some "node_modules") :
    (step parts state i).2 = state.2 := by simp [step,other]

theorem marker_required (parts : Array String) (steps : List Nat) (previous : Option Nat)
    (h : ∀ i ∈ steps, keyStart parts i = false) :
    steps.foldl (step parts) (false,previous) = (false,previous) := by
  induction steps with
  | nil => rfl
  | cons i tail ih =>
    have same : step parts (false,previous) i = (false,previous) := by simp [step,h i (by simp)]
    rw [List.foldl_cons,same]
    exact ih fun j hj => h j (List.mem_cons_of_mem _ hj)

theorem delimiter (parts : Array String) (steps : List Nat) (s : Bool × Option Nat) (pos : Nat)
    (initial : ∀ i, s.2 = some i → parts[i]? = some "node_modules")
    (done : (steps.foldl (step parts) s).2 = some pos) :
    parts[pos]? = some "node_modules" := by
  induction steps generalizing s with
  | nil => exact initial pos done
  | cons i tail ih =>
    apply ih (step parts s i) _ done
    intro j eq
    simp only [step] at eq
    split at eq
    · rename_i ok
      simp at ok eq
      exact eq ▸ ok.2
    · exact initial j eq

end Vnpm.Api.ArbReifyLinked
