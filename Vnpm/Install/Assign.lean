import Vnpm.Install.Replacement
import Vnpm.Install.Materialize

namespace Vnpm.Install.Materialize

open Graph Transaction

/-- Reject a missing staged package and a stray package supplied for
    removal. Preserve the diff's destination through the I/O boundary. -/
def Task.assign (t : Task) (staged : Option String) : Except Graph.Error Pending :=
  match t.edit.desired?, staged with
  | none, none => .ok ⟨t.location,none⟩
  | some n, some src =>
    if n.location == t.location then .ok ⟨t.location,some src⟩
    else .error ⟨"EINSTALL","Mismatched replacement path"⟩
  | _, _ => .error ⟨"EINSTALL","Staged package does not match install action"⟩

end Vnpm.Install.Materialize
