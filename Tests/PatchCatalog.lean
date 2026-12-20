import Vnpm.Proofs.PatchCatalog

namespace Tests.PatchCatalog

open Vnpm Patch.Catalog Resolver.Patches

def run : IO Unit := do
  let rules := [selector "p" (.str "one.patch"), selector "p@^2" (.str "two.patch"),
    selector "q" (.str "one.patch"), selector "p@1" (.str "q/../three.patch"),
    selector "r" (.str "three.patch")]
  let ctx : Package.Spec.Context := ⟨"/project","/home"⟩
  let .ok p := Package.Spec.parse ctx "p" | throw (IO.userError "patch package name")
  let change := remove rules p
  unless change.removed.map (·.key) == ["p","p@^2","p@1"] && change.keep.map (·.key) == ["q","r"] do
    throw (IO.userError "patch rm name scope")
  let .ok ["two.patch"] := deletions "/project" change | throw (IO.userError "patch rm shared files")
  for bad in ["../evil", ".git/config", "/etc/passwd", "a/../package.json", ".npmrc", "node_modules/a"] do
    let changes := remove [selector "p" (.str bad)] p
    if (deletions "/project" changes).isOk then throw (IO.userError s!"patch rm unsafe target {bad}")
  let .ok version := Package.Spec.parse ctx "p@^2" | throw (IO.userError "patch selector")
  unless (remove rules version).removed.map (·.key) == ["p@^2"] do
    throw (IO.userError "patch rm version scope")
  IO.println "Patch selector removal, shared files and metadata safety passed."

end Tests.PatchCatalog
