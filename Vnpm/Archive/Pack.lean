import Vnpm.Archive.Writer
import Vnpm.Package.Format

namespace Vnpm.Archive.Pack

/-- pacote checks the path passed to tar's filter, stripping its first
    component if present, before the 'package/' prefix has been added. -/
def isBin (pkg : Json) (name : String) : Bool :=
  let path := if name.contains '/' then ((name.dropWhile (· != '/')).drop 1).toString else name
  (pkg.get "bin").fields.any (·.2 == .str path)

def portable (mode : Nat) (executable : Bool) : Nat :=
  ((mode ||| 0o600 ||| (if executable then 0o111 else 0)) &&& 0o7755)

def stripManifest (doc : Package.Document) : ByteArray :=
  if (doc.content.get? "patchedDependencies").isSome then
    ((Package.layout doc.raw).render (doc.content.erase "patchedDependencies")).toUTF8
  else doc.raw.toUTF8

def member (pkg : Json) (name : String) (mode : Nat) (data : ByteArray) : Except String Entry := do
  let parts := name.splitOn "/"
  if h : safePath parts then
    return {path := ⟨parts, h⟩, mode := portable mode (isBin pkg name), bytes := data}
  throw ("invalid package member: " ++ name)

end Vnpm.Archive.Pack
