import Vnpm.Runtime.Digest
import Vnpm.Runtime.Extract
import Vnpm.Proofs.Extract

namespace Tests.Extract

open Vnpm Vnpm.Archive Vnpm.Install.Extract

def file (name text : String) : IO Entry := do
  let .ok (some path) := Archive.path ("package/" ++ name) | throw (IO.userError "test member")
  return {path, mode := 0o644, bytes := text.toUTF8}

def run : IO Unit := do
  let payload := "fixture".toUTF8
  let hash ← Runtime.measure .sha512 payload
  let .ok checked ← Runtime.verify hash.render payload | throw (IO.userError "self-check failed")
  unless (authorize (some hash.render) (.checked checked)).isOk &&
      !(authorize (some hash.render) (.measured payload hash)).isOk &&
      !(authorize (some "sha512-YQ==") (.checked checked)).isOk do
    throw (IO.userError "extraction accepted unrelated content")
  let git ← file "a/.gitignore" "ignored"
  let npm ← file "a/.npmignore" "kept"
  let bin ← file "tool" "#!/bin/sh"
  let pkg := Json.obj [("bin", .obj [("x",.str "tool")])]
  for inputs in [#[git,npm,bin], #[npm,git,bin]] do
    let .ok plan := members inputs pkg 0o077 0o022 true | throw (IO.userError "invalid members")
    IO.FS.withTempDir fun dir => do
      let root := dir / "new"
      Runtime.Extract.write root plan
      unless (← IO.FS.readFile (root / "a/.npmignore")) == "kept" &&
          !(← (root / "a/.gitignore").pathExists) &&
          (← Runtime.Pack.modes root ["a/.npmignore", "tool"]) == #[0o600,0o711] do
        throw (IO.userError "incorrect install ignore priority or modes")
  IO.FS.withTempDir fun dir => do
    let .ok conflict := members #[← file "a" "data", npm] pkg 0 0 false |
      throw (IO.userError "unexpected decode failure")
    let .error _ ← (Runtime.Extract.write (dir / "dest") conflict).toBaseIO |
      throw (IO.userError "file used as a directory")
  IO.println "Archive source claims, permission masks, ignore replacement and path collisions passed."

end Tests.Extract
