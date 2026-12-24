namespace Vnpm.Config.DependencyRules

inductive Side where
  | includeType | omitType
  deriving Repr, DecidableEq

inductive Check where
  | prod | dev | truthy | yes | no
  deriving Repr, DecidableEq

structure Condition where
  key : String
  check : Check
  side : Side
  deriving Repr, DecidableEq

/-- The first matching condition of each group appends a single value.
    Keep independent "also" and "dev" groups because aliases to the old
    array can observe both pushes, before unique values are selected. -/
def groups : List (String × List Condition) := [
  ("dev",[⟨"only",.prod,.omitType⟩,⟨"production",.truthy,.omitType⟩,⟨"production",.no,.includeType⟩]),
  ("dev",[⟨"also",.dev,.includeType⟩]),
  ("dev",[⟨"dev",.truthy,.includeType⟩]),
  ("optional",[⟨"optional",.no,.omitType⟩,⟨"optional",.yes,.includeType⟩])]

def triggers := ["also","dev","include","only","optional","production"]

end Vnpm.Config.DependencyRules
