import Vnpm.Proofs.Implicit

namespace Tests.Implicit

open Vnpm Vnpm.Lifecycle.Implicit Vnpm.Runtime.Transaction

def run : IO Unit := do
  let grants := [("p",Json.bool true)]
  let s := snapshot true {entries := grants}
  let implicitEmpty := snapshot true {}
  let files := ["patches/a.patch","patches/p.patch"]
  let silent : Config.Layers := ({} : Config.Layers).set .cli {bindings := [("loglevel",.text "silent")]}
  let refused := CLI.commandError silent "ESTRICTALLOWSCRIPTS" "denied"
  let other := CLI.commandError silent "EPATCHFAILED" "ESTRICTALLOWSCRIPTS"
  unless refused.stderr.isEmpty && refused.stdout.isEmpty && s.reject refused &&
      implicitEmpty.reject refused && !s.reject other && !(snapshot false {}).reject refused &&
      s.early files == [] && s.after files false == [] && s.after files true == files &&
      (snapshot false {}).early files == files && s.access.review == some grants &&
      (s.access.build {}).entries.isEmpty && implicitEmpty.access.review == some [] do
    throw (IO.userError "implicit policy snapshot and patch restoration")
  IO.FS.withTempDir fun root => do
    let original := "{\r\n\t\"name\": \"demo\"\r\n}"
    let writes : List Write := [⟨"patches/new.patch",none,"patch"⟩,⟨"package.json",some original,"next"⟩]
    IO.FS.writeFile (root / "package.json") original
    IO.Prim.setAccessRights (root / "package.json") 0o640
    withSession root (·.write writes)
    IO.FS.writeFile (root / "package.json") "other"
    unless (← (withSession root (·.restoreFiles writes)).toBaseIO).toOption.isNone &&
        (← read? root "package.json") == some "other" && (← read? root "patches/new.patch") == some "patch" do
      throw (IO.userError "unexpected concurrent restoration")
    IO.FS.writeFile (root / "package.json") "next"
    let fail := fun (a : Install.Transaction.Action) => do
      if a.paths.contains "package.json" then throw (IO.userError "interrupted restore")
    unless (← (withSession root (·.restoreFiles writes) fail).toBaseIO).toOption.isNone &&
        (← read? root "patches/new.patch") == some "patch" do
      throw (IO.userError "partial restoration escaped the session")
    withSession root (·.restoreFiles writes)
    unless (← read? root "package.json") == some original && (← read? root "patches/new.patch").isNone &&
        (← Runtime.Pack.modes root ["package.json"]) == #[0o640] && (← root.readDir).size == 2 do
      throw (IO.userError "file and mode restoration")
  IO.println "Implicit review snapshots, silent refusal identity and deferred patch removal passed."

end Tests.Implicit
