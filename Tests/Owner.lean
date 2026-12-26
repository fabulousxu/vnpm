import Vnpm.Registry.Owner
import Vnpm.Commands.Owner
import Vnpm.Commands.Completion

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
  -- test/lib/commands/owner.js: existing owners, including a duplicate
  -- record, are described from the first registry entry.
  let first := b.set "email" (.str "first@example.invalid")
  let some prior := OwnerCommand.unchanged? .add "b" [a,first,b] |
    throw (IO.userError "missing duplicate diagnostic")
  unless prior.key == "owner add" && prior.level == .info &&
      prior.body == "Already a package owner: b <first@example.invalid>" do
    throw (IO.userError "first maintainer email")
  let some absent := OwnerCommand.unchanged? .remove "b" [a] |
    throw (IO.userError "missing non-owner diagnostic")
  unless absent.key == "owner rm" && absent.body == "Not a package owner: b" &&
      (OwnerCommand.unchanged? .remove "a" [a]).isNone &&
      (OwnerCommand.unchanged? .add "b" [a]).isNone do
    throw (IO.userError "unchanged owner diagnostic conditions")
  for value in ["a\nb","a\rb","a\x1b[31m","?private","--password"] do
    unless CLI.Trace.registryField value == "***" do throw (IO.userError "private owner field")
  let base := "http://127.0.0.1/"
  let r : Registry.Http.Response := ⟨"unrelated",200,"",[],.empty,false,1⟩
  let lookup := OwnerCommand.httpEvent base "pkg" (base ++ "pkg") r 4
  let hidden := OwnerCommand.httpEvent base "pkg" (base ++ "pkg?private") r 5
  let update := OwnerCommand.httpEvent base "pkg" (base ++ "pkg/-rev/one") r 6 (some "secret")
  unless lookup.body == "GET 200 http://127.0.0.1/pkg 4ms (cache skip)" &&
      hidden.body == "GET 200 *** 5ms (cache skip)" && update.body == "PUT 200 *** 6ms" do
    throw (IO.userError "owner request display boundary")
  for (name,rev) in [("p\nq", some "one"), ("pkg", some "r\t2"), ("pkg", some "a\r")] do
    unless (OwnerCommand.httpEvent base name (base ++ "pkg/-rev/one") r 6 rev).body ==
        "PUT 200 *** 6ms" do throw (IO.userError "raw revision and package components")
  -- owner.js completion / basic commands. Pass the same positional vectors
  -- to the provider selector, including a command other than owner.
  for (words, expected) in [(["npm","foo"],[]),(["npm","owner"],["add","rm","ls"]),
      (["npm","owner","add"],[]),(["npm","owner","ls"],[]),(["npm","owner","rm","foo"],[])] do
    let c : Completion.Cursor := ⟨none,"","",words,words,false,none⟩
    unless Completion.plan c == .ready expected do throw (IO.userError "owner completion dispatch")
  IO.println "Owner identity, single revision, duplicate, last owner and field preservation passed."

end Tests.Owner
