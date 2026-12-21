import Vnpm.Proofs.Retention
import Vnpm.Runtime.TreeScripts

namespace Vnpm.Runtime.BuildScripts

open Graph Install.Retention CLI

theorem omission_iff (tree : Tree) (prior drop : Locations) (loc : String)
    (optional : Bool) (error : Result) (signal : Option Result) :
    disposition tree prior loc optional error signal = .omitBranch drop ↔
      optional = true ∧ dropOnError tree prior loc = some drop ∧ signal = none := by
  cases optional <;> cases h : dropOnError tree prior loc <;> cases signal <;>
    simp [disposition, h]

theorem checks_branch {tree : Tree} {prior drop : Locations} {loc : String}
    {optional : Bool} {error : Result} {signal : Option Result}
    (dropped : disposition tree prior loc optional error signal = .omitBranch drop) :
    drop.contains loc = true ∧ signal = none ∧
    ∀ x ∈ drop.toList, (tree.flagsAt x).optional = true ∧
      ∃ n, tree.node? x = some n ∧ Install.Materialize.writable n = true ∧
        n.workspace = false ∧ n.isRoot = false := by
  obtain ⟨_, handled, clean⟩ := (omission_iff ..).mp dropped
  refine ⟨(drop_checked tree prior drop loc handled).1, clean, ?_⟩
  simp [dropOnError, guard, Option.bind_eq_some_iff] at handled
  have all := handled.2.2.2
  rw [← Std.HashSet.all_toList] at all
  intro x mem
  have ok := List.all_eq_true.mp all x mem
  cases h : tree.node? x <;> simp [disposable, h, and_assoc] at ok ⊢
  exact ⟨ok.1,ok.2.1,ok.2.2.1,ok.2.2.2.1⟩

theorem mandatory (tree : Tree) (prior : Locations) (loc : String) (optional : Bool)
    (error : Result) (signal : Option Result) (required : (tree.flagsAt loc).optional = false) :
    disposition tree prior loc optional error signal = .abort error false := by
  simp [disposition, required_fatal tree prior loc required]

theorem interrupted (tree : Tree) (prior : Locations) (loc : String) (optional : Bool)
    (error signal : Result) :
    disposition tree prior loc optional error (some signal) = .abort error false ∨
    disposition tree prior loc optional error (some signal) = .abort signal true := by
  unfold disposition
  split <;> simp

end Vnpm.Runtime.BuildScripts

namespace Vnpm.Runtime.TreeScripts

open BuildScripts Graph

theorem first (p : Problem) (n : Node) (event : String) (cmd : Json) (r : Execution) (stop : Bool) :
    record (some p) n event cmd r stop = some p := by
  rfl

theorem no_child_error (n : Node) (event : String) (cmd : Json) (r : Execution) (stop : Bool)
    (ok : r.failure = none) : problem n event cmd r stop = none := by
  simp [problem, ok]

theorem foreground (e : Script.Failure) :
    streams {failure := some e} = [("stdout",some .null), ("stderr",some .null)] := by
  rfl

theorem background (e : Script.Failure) (out err : String) :
    streams {failure := some e, captured := some (out, err)} =
      [("stdout",some (.str (Config.redact out))), ("stderr",some (.str (Config.redact err)))] := by
  rfl

theorem reported_status (n : Node) (event cmd shell dir : String) (code : UInt32)
    (captured : Option (String × String)) :
    let r : Execution := ⟨some (.status dir shell cmd code),captured⟩
    ∃ p, problem n event (.str cmd) r false = some p ∧
      p.fields.lookup "code" = some (some (.num code.toNat)) ∧
      p.fields.lookup "signal" = some (some .null) := by
  exact ⟨_,rfl,rfl,rfl⟩

theorem reported_signal (n : Node) (event cmd shell dir sig : String)
    (captured : Option (String × String)) :
    let r : Execution := ⟨some (.signal dir shell cmd sig),captured⟩
    ∃ p, problem n event (.str cmd) r false = some p ∧
      p.fields.lookup "code" = some (some .null) ∧
      p.fields.lookup "signal" = some (some (.str sig)) := by
  exact ⟨_,rfl,rfl,rfl⟩

theorem no_spawn (n : Node) (event cmd shell dir : String)
    (captured : Option (String × String)) :
    let r : Execution := ⟨some (.missing dir shell),captured⟩
    ∃ p, problem n event (.str cmd) r false = some p ∧
      p.fields.lookup "code" = some (some (.str "ENOENT")) ∧
      p.fields.lookup "syscall" = some (text ("spawn " ++ shell)) ∧
      p.fields.lookup "path" = some (text dir) := by
  exact ⟨_,rfl,rfl,rfl,rfl⟩

end Vnpm.Runtime.TreeScripts
