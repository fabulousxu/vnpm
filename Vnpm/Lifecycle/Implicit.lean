import Vnpm.Lifecycle.Reify

namespace Vnpm.Lifecycle.Implicit

/-- Implicit updates never take their execution grants from package.json.
    In strict mode a missing policy still freezes an empty review list. -/
structure Snapshot where
  review : Option Json.Fields := none
  deriving Repr

def snapshot (strict : Bool) (policy : AllowScripts.Resolution) : Snapshot :=
  ⟨if strict then some policy.entries else none⟩

def Snapshot.access (s : Snapshot) : Reify.Access := {review := s.review}

def Snapshot.restore (s : Snapshot) (code : String) : Bool :=
  s.review.isSome && code == "ESTRICTALLOWSCRIPTS"

def Snapshot.reject (s : Snapshot) (result : CLI.Result) := s.restore result.errorCode

/-- A strict removal must keep the original file available until the
    script check has succeeded. -/
def Snapshot.early (s : Snapshot) (removed : List String) :=
  if s.review.isSome then [] else removed

def Snapshot.after (s : Snapshot) (removed : List String) (ok : Bool) :=
  if s.review.isSome && ok then removed else []

end Vnpm.Lifecycle.Implicit
