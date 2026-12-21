import Vnpm.Api.Version
import Vnpm.Proofs.Bump
import Vnpm.Proofs.GitPlan
import Vnpm.Proofs.Lifecycle

namespace Vnpm.Api.Version

open Package

theorem scheduled_effects (ignore : Bool) :
    (schedule ignore).filter (fun x => x == "save" || x == "git") = ["save","git"] := by
  cases ignore <;> rfl

theorem ignored_scripts (event : String) (mem : event ∈ schedule true) :
    event ≠ "preversion" ∧ event ≠ "version" ∧ event ≠ "postversion" := by
  change event ∈ ["save","git"] at mem
  simp at mem
  rcases mem with rfl|rfl <;> decide

theorem script_positions :
    (schedule false).takeWhile (· != "save") = ["preversion"] ∧
    (schedule false).dropWhile (· != "save") = ["save","version","git","postversion"] := by
  decide

theorem rejected_input (current : String) (id tag : Option String) (allow ignore : Bool) :
    select current none id allow ignore tag = .null := by rfl

theorem invalid_id (current req : String) (tag : Option String) (allow ignore : Bool)
    (pre : req.startsWith "pre") :
    select current (some req) none allow ignore tag = .null := by
  simp [select,pre]

theorem matches_cli {current req id : String} {tag : Option String} {allow : Bool}
    {change : Bump.Change} (ignore : Bool)
    (cli : Bump.choose current req id allow tag = .ok change) :
    select current (some req) (some id) allow ignore tag = ready change ignore := by
  simp [select]
  unfold Bump.choose at cli
  split at cli <;> try contradiction
  rename_i eqn
  cases cli
  rw [eqn]
  rfl

theorem next_changed {current req : String} {id tag : Option String} {ignore : Bool}
    {next : String}
    (ok : (select current (some req) id false ignore tag).get? "next" = some (.str next)) :
    some next ≠ SemVer.clean current := by
  simp only [select,Id.run,pure] at ok
  split at ok
  · contradiction
  · split at ok
    · rename_i selected
      have eqn : _ = next := Json.str.inj (Option.some.inj ok)
      rw [← eqn]
      exact (Bump.selected_changed selected).2
    · contradiction
    · contradiction

theorem permission_iff {state : GitPlan.State} {force : Bool} {warnings : Json}
    (ok : authorize state force = .ok (.arr [.bool true,warnings])) :
    state = .clean ∨ (state = .dirty ∧ force) := by
  cases state <;> cases force <;> simp [authorize,GitPlan.check,policy,GitPlan.disabled] at ok ⊢

theorem dirty_rejected :
    permission (.arr [.str "dirty",.bool false]) =
      .error {message := "Git working directory not clean."} := by rfl

theorem no_git (locked : Bool) :
    steps (.arr [.bool false,.bool locked]) = .ok (.arr []) := by rfl

theorem add_lock_iff (enabled locked : Bool) :
    "package-lock.json" ∈ (GitPlan.steps {publishTag := enabled} locked).map stepName ↔
      enabled ∧ locked := by
  cases enabled <;> cases locked <;> simp [GitPlan.steps,stepName]

theorem tag_suffix (locked : Bool) :
    ((GitPlan.steps {publishTag := true} locked).map stepName).reverse.take 2 = ["tag","commit"] := by
  cases locked <;> rfl

theorem commit_message (v message : String) (hooks same sign : Bool) :
    ∃ args, command (.arr [.str "commit",.str v,.bool hooks,.bool same,.bool sign,.str message]) =
        .ok (strings args) ∧ args.reverse.take 2 = [message.replace "%s" v,"-m"] := by
  cases hooks <;> cases same <;> cases sign <;> exact ⟨_,rfl,rfl⟩

theorem tag_target (v tagPrefix message : String) (same sign : Bool) :
    ∃ args, command (.arr [.str "tag",.str v,.str tagPrefix,.bool same,.bool sign,.str message]) =
        .ok (strings args) ∧ args.getLast? = some (tagPrefix ++ v) := by
  exact ⟨_,rfl,rfl⟩

end Vnpm.Api.Version
