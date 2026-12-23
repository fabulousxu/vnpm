import Vnpm.Package.Update
import Vnpm.SemVer.RangeParse

namespace Vnpm.Package.Platform

open Update

structure Environment where
  os : String
  cpu : String
  libc : String := ""
  deriving Repr

def engine (actual : String) (required : Json) : Bool :=
  if actual.isEmpty || !truthy required then true
  else required.string?.any (fun text => (SemVer.Range.parse text false true).any (·.satisfies actual))

def engineOk (pkg : Json) (npm node : String) (force := false) : Bool :=
  let engines := pkg.get "engines"
  (force || engine node (engines.get "node")) && engine npm (engines.get "npm")

/-- An explicit negation takes precedence over a matching allow-list entry.
    'any' is special only as the single element. -/
def checkList (value : String) (allowed : List String) : Bool :=
  allowed == ["any"] || (!allowed.contains ("!" ++ value) &&
    ((!value.startsWith "!" && allowed.contains value) || allowed.all (·.startsWith "!")))

def supported (value : String) (required : Json) : Bool :=
  if !truthy required then true
  else if let .str key := required then checkList value [key]
  else required.items.all (·.string?.isSome) && checkList value (required.items.filterMap Json.string?)

def platformOk (pkg : Json) (env : Environment) (force := false) : Bool :=
  force || (supported env.os (pkg.get "os") && supported env.cpu (pkg.get "cpu") &&
    (!truthy (pkg.get "libc") || (!env.libc.isEmpty && supported env.libc (pkg.get "libc"))))

end Vnpm.Package.Platform
