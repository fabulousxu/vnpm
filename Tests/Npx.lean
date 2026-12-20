import Vnpm.Proofs.Npx
import Lean.Data.Json

namespace Tests.Npx

open Vnpm.CLI

def probe (text : String) : IO Lean.Json := do
  let args ← IO.ofExcept (Lean.Json.parse text >>= Lean.fromJson? (α := List String))
  let s := Npx.rewrite args
  return Lean.Json.arr #[Lean.toJson s.args,Lean.toJson s.warning]

def run : IO Unit := do
  for (args, expected) in [
      ([], ["exec"]), (["-p","p","tool","-p","--quiet"],["exec","--package","p","--","tool","-p","--quiet"]),
      (["-q","--no-install","cmd","--yes"],["exec","--loglevel","warn","--yes=false","--","cmd","--yes"]),
      (["--shell=bash","-c","--","z"],["exec","--script-shell=bash","--call","--","--","z"]),
      (["--","-n","x"],["exec","--","-n","x"]), (["--package","--ignore-existing"], ["exec","--package","--ignore-existing"]),
      (["-q=--v=cmd","a"], ["exec","--loglevel","warn","--version","--","cmd","a"])] do
    let state := Npx.rewrite args
    unless state.args == expected && state.warning.isEmpty do throw (IO.userError ("npx rewrite " ++ reprStr args))
  let old := Npx.rewrite ["-n","--yes","--ignore-existing","cmd","--node-arg"]
  unless old.args == ["exec","--","cmd","--node-arg"] && old.warning ==
      "npx: the --n argument has been removed.\nnpx: the --ignore-existing argument has been removed.\nSee `npm help exec` for more information\n" do
    throw (IO.userError "npx removed flag diagnostic or value boundary")
  IO.println "npx shorthand expansion, positional boundary and removed arguments passed."

end Tests.Npx
