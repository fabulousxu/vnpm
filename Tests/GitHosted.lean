import Lean.Data.Json
import Vnpm.Package.GitRemote
import Vnpm.Package.Spec

namespace Tests.GitHosted

open Vnpm Vnpm.Package

def git? (url : String) : Option Spec.Git := do
  let r ← (Spec.parse ⟨"/root", "/home"⟩ url).toOption
  let .git g := r.source | none
  return GitHosted.transport g

def probe (url : String) : Lean.Json := Id.run do
  let some g := git? url | return .null
  let some sha := GitSource.id? (String.ofList (List.replicate 40 'a')) | return .null
  let pkg := GitSource.manifest g sha (.obj [])
  return Lean.toJson [g.save, g.fetch.getD "", pkg.text "_from", pkg.text "_resolved"]

def run : IO Unit := do
  for input in ["u/r", "github:u/r", "git@github.com:u/r.git", "git://github.com/u/r.git",
                "git+https://github.com/u/r.git", "https://github.com/u/r"] do
    let some g := git? (input ++ "#semver:^2") | throw (IO.userError input)
    let .ok (.fetch u) := GitRemote.route false g | throw (IO.userError "no public Git endpoint")
    unless u.url == "https://github.com/u/r.git" && g.attrs.range == some "^2" &&
        GitHosted.fromSpec g == "github:u/r#semver:^2" && !(GitRemote.route true g).isOk do
      throw (IO.userError ("unexpected endpoint " ++ input))
  for input in ["https://x:y@github.com/u/r", "github:x/%2e%2e", "github:x/%00",
                "github:x/r%3Fq", "github:x/r%23ref"] do
    let some g := git? input | throw (IO.userError ("unexpected parse " ++ input))
    if (GitRemote.route false g).isOk then throw (IO.userError ("accepted " ++ input))
  IO.println "Hosted Git: equivalent public endpoints, offline refusal and invalid paths passed."

end Tests.GitHosted
