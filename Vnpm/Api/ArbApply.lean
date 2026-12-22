import Vnpm.Api.ArbSelectors

namespace Vnpm.Api.ArbApply
open Package.Extensions

/-- Dependency specs and metadata values use opaque indexes into a JS
    array for this call. Only keys and field presence affect the merge. -/
def slot : Json → Bool
  | .num n => n.render.toNat?.isSome
  | _ => false

def group (data : Json) :=
  object data && data.fields.all fun entry => slot entry.2

def validField (entry : String × Json) :=
  if entry.1 == "peerDependenciesMeta" then
    object entry.2 && entry.2.fields.all fun p => group p.2
  else fields.contains entry.1 && group entry.2

def valid (j : Json) : Bool :=
  object j && j.fields.all validField

def merged (result : Applied) : Json :=
  .obj [("pkg",result.pkg),("applied",result.provenance.getD .null)]

def apply (key : String) (pkg ext : Json) : Result := do
  if !valid pkg || !valid ext then throw invalid
  return ArbSelectors.report merged (applyRule pkg ⟨key,"",none,ext⟩)

def plan : Json → Result
  | .arr [.str key,pkg,ext] => apply key pkg ext
  | _ => .error invalid

end Vnpm.Api.ArbApply
