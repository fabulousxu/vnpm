import Lean.Data.Json
import Vnpm.Proofs.PatchApply
import Vnpm.Runtime.PatchApply
import Vnpm.Runtime.BinLinks

namespace Tests.PatchApply

open Vnpm Vnpm.Patch

def probe (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let .ok files := Patch.parse (d.text "patch") | return .null
  let some f := files[0]? | return .null
  let some result := Patch.apply (d.text "source") f | return .bool false
  return .str result

def filesystem (text before : String) : IO Unit := IO.FS.withTempDir fun base => do
  let file := base / "test.patch"
  let dir := base / "pkg"
  IO.FS.createDirAll (dir / "lib")
  IO.FS.writeFile file text
  let .ok patch ← Runtime.Patches.reader base.toString "test.patch" file.toString |
    throw (IO.userError "patch not registered")
  let .ok () ← Runtime.PatchApply.confirm base.toString patch | throw (IO.userError "stale patch")
  IO.FS.writeFile file (text ++ "\n")
  let .error e ← Runtime.PatchApply.confirm base.toString patch |
    throw (IO.userError "changed patch accepted")
  unless e.code == "EPATCHINTEGRITY" do throw (IO.userError "wrong integrity error")
  IO.FS.removeFile file
  let .error e ← Runtime.PatchApply.confirm base.toString patch |
    throw (IO.userError "missing patch accepted")
  unless e.code == "EPATCHNOTFOUND" do throw (IO.userError "wrong missing patch error")
  IO.FS.writeFile (base / "external") before
  Runtime.symlink "../../external" (dir / "lib/p")
  let .error e ← (Runtime.PatchApply.applyTo dir patch.content).run |
    throw (IO.userError "patch edited symbolic link")
  unless e.code == "EPATCHUNSAFE" && (← IO.FS.readFile (base / "external")) == before &&
      (← (dir / "lib/p").symlinkMetadata).type == .symlink do
    throw (IO.userError "patch escaped staging directory")

def run : IO Unit := do
  let text := "--- a/lib/p\n+++ b/lib/p\n@@ -1,3 +1,3 @@\n context\n-old\n+new\n last\n"
  let .ok #[f] := Patch.parse text | throw (IO.userError "patch parsing error")
  let .ok (some dest) := target f | throw (IO.userError "missing patch target")
  unless dest.path.text == "lib/p" && dest.kind == .modify do throw (IO.userError "patch target")
  let before := "unrelated\ncontext\nold\nlast\n"
  unless Patch.apply before f == some "unrelated\ncontext\nnew\nlast\n" &&
      Patch.apply "context\nchanged\nlast\n" f == none &&
      Patch.apply "context\r\nold\r\nlast\r\n" f == some "context\r\nnew\r\nlast\r\n" do
    throw (IO.userError "strict hunk matching")
  for path in ["../outer","a/../../outer","b/../outer","/etc/file",".git/config","b/.GiT/file"] do
    if (target {f with next := path}).isOk then throw (IO.userError "escaped the package")
  for patch in [text.replace "-old" "bad", text.replace "1,3" "1,4", text ++ "invalid\n"] do
    if (Patch.parse patch).isOk then throw (IO.userError "invalid patch accepted")
  let .ok (some create) := target {f with prior := "/dev/null"} | throw (IO.userError "file addition")
  let .ok (some delete) := target {f with next := "/dev/null"} | throw (IO.userError "file deletion")
  unless (update f create (some before)).isOk == false && (update f delete (some "changed")).isOk == false do
    throw (IO.userError "patch drift permitted")
  let .ok none := update f delete (some before) | throw (IO.userError "delete not applied")
  filesystem text before
  IO.println "Strict patch parsing, matching, CRLF, creation, deletion and unsafe target checks passed."

end Tests.PatchApply
