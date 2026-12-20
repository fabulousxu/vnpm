import Vnpm.Registry.Owner

namespace Tests.Owner

open Vnpm Registry.Owner

def run : IO Unit := do
  let a := Json.obj [("name",.str "a"),("role",.str "lead")]
  let b := Json.obj [("name",.str "b"),("email",.str "b@example.invalid"),("other",.bool true)]
  let pkg := Json.obj [("_id",.str "@s/p"),("_rev",.str "a/b"),("maintainers",.arr [a])]
  let add := plan .add "b" "@s/p" b
  let .ok (some u) := add pkg | throw (IO.userError "valid registry owner")
  unless u.path == "/@s%2fp/-rev/a%2Fb" && u.owners == [a,b.erase "other"] &&
      (u.submit true).isNone && (u.submit false).isSome do throw (IO.userError "owner revision and fields")
  let .ok none := add u.body | throw (IO.userError "repeat owner")
  let .ok (some next) := plan .remove "b" "@s/p" b u.body | throw (IO.userError "remove owner")
  unless next.body == pkg do throw (IO.userError "other owners unchanged")
  let .error .last := plan .remove "a" "@s/p" a (pkg.set "maintainers" (.arr [a,a])) |
    throw (IO.userError "last owner")
  let .error .mismatch := plan .add "z" "@s/p" b pkg | throw (IO.userError "unexpected identity")
  let .error .mismatch := add (pkg.set "_id" (.str "other")) | throw (IO.userError "unexpected package")
  let .error .invalid := add (pkg.set "maintainers" (.arr [.obj []])) | throw (IO.userError "empty name")
  for rev in ["",".","..","x\r\ny"] do
    let .error .revision := add (pkg.set "_rev" (.str rev)) | throw (IO.userError "bad revision")
  IO.println "Owner identity, single revision, duplicate, last owner and field preservation passed."

end Tests.Owner
