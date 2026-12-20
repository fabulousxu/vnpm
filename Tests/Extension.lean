import Vnpm.Runtime.Extension

namespace Tests.Extension

open Vnpm Vnpm.Graph.Extension

def run : IO Unit := do
  let root := "/opt/project"
  unless (plan root {file := "custom.mjs"}).toOption == some (.explicit "/opt/project/custom.mjs") &&
      (plan root {ignore := true, file := "../outside.js"}).toOption == some .disabled &&
      !(plan root {file := "/opt/project-other/x.mjs"}).isOk &&
      !(plan root {file := "a/../../other.mjs"}).isOk &&
      !(choose root true true).isOk && (choose root true false).isOk do
    throw (IO.userError "project extension lookup")
  IO.FS.withTempDir fun dir => do
    let file := dir / ".npm-extension.cjs"
    IO.FS.writeFile file "throw new Error('must not execute')"
    let .error e ← Runtime.Extension.check dir.toString {} |
      throw (IO.userError "unsupported extension silently accepted")
    unless e.code == "ENOTSUP" && (← Runtime.Extension.check dir.toString {ignore := true}).isOk do
      throw (IO.userError "extension execution policy")
  IO.println "Project extension conflict, confinement and disabled execution passed."

end Tests.Extension
