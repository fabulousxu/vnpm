import Vnpm.Proofs.Prepare

namespace Tests.Prepare

open Vnpm Vnpm.Lifecycle.Prepare

def run : IO Unit := do
  let ctx : Package.Spec.Context := ⟨"/root","/home/x"⟩
  let p : Policy := {ctx,entries := [("file:./a",.bool true)]}
  let cmd := Json.str "echo ready"
  let hooks : Json := .obj [("prepare",cmd), ("prepack",.str "exit 71"), ("install",.str "exit 72")]
  let pkg := Json.obj [("scripts",hooks),("name",.str "x"),("version",.str "1.0.0"),("_resolved",.str "file:a")]
  let dirs := explicitDirs ctx "/root" ["./b","file:/var/c","d@file:a","p","./file.tgz","1.0.0"]
  let deny := {p with direct := dirs,entries := p.entries ++ [("file:/root/a",.bool false)]}
  let registry := {p with entries := [("x",.bool true),("x@1.0.0",.bool true)]}
  unless dirs == ["/root","/root/b","/var/c","/root/a"] &&
      command p "/root/a" pkg == some cmd &&
      command p "/root/b" pkg == none &&
      command registry "/root/a" pkg == none &&
      command deny "/root/a" pkg == none &&
      command deny "/root/b" pkg == some cmd &&
      command {deny with bypass := true} "/root/a" pkg == some cmd &&
      command {deny with bypass := true,ignore := true} "/root/a" pkg == none &&
      command p "/root/a" (pkg.set "scripts" (hooks.erase "prepare")) == none &&
      command p "/root/a" (pkg.set "scripts" (hooks.set "prepare" .null)) == none &&
      env "/root/a" (some "sha512-X") == [("npm_package_resolved","/root/a"),("npm_package_integrity","sha512-X")] do
    throw (IO.userError "directory prepare source, command or environment")
  IO.println "Directory prepare grants, explicit paths, refusals and hook isolation passed."

end Tests.Prepare
