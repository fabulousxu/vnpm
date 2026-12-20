import Vnpm.Proofs.PatchRebase
import Vnpm.Runtime.PatchRebase

namespace Tests.PatchRebase

open Vnpm Vnpm.Runtime Patch.Rebase

def input (name text : String) : IO Install.Extract.Member := do
  let .ok (some path) := Archive.path ("package/" ++ name) | throw (IO.userError "test patch target")
  return ⟨path,text.toUTF8,0o644⟩

def run : IO Unit := do
  let a ← input "a" "base\n"
  let old : Extract.PackageFiles := ⟨.null,#[a,← input "b" "x\n"]⟩
  let next : Extract.PackageFiles := ⟨.null,#[a,← input "b" "y\n"]⟩
  let bad : Extract.PackageFiles := ⟨.null,#[← input "a" "new version\n",← input "b" "x\n"]⟩
  let text := "--- a/a\n+++ b/a\n@@ -1,1 +1,1 @@\n-base\n+patched\n"
  let marker := Patch.Registration.marker (Resolver.Patches.selector "p@1.0.0" (.str "p.patch"))
  let .ok (.merged diff) ← Vnpm.Runtime.PatchRebase.run {} old next text.toUTF8 marker |
    throw (IO.userError "clean merge failed")
  unless diff.contains "-base\n+patched\n" && !diff.contains "b/b" do
    throw (IO.userError "merge captured changes unrelated to the patch")
  let .ok (.conflict files) ← Vnpm.Runtime.PatchRebase.run {} old bad text.toUTF8 marker |
    throw (IO.userError "conflict not detected")
  let data := PatchFiles.original ⟨.null,files⟩
  unless data[Patch.Create.marker]? == some (marker.render "" ++ "\n") &&
      data["a"]?.any (·.contains "<<<<<<< HEAD") && !data.keys.any (·.startsWith ".git/") do
    throw (IO.userError "missing conflict output or leaked Git administrative files")
  let .ok (.stale "patch could not be applied to a") ← Vnpm.Runtime.PatchRebase.run {} bad old text.toUTF8 marker |
    throw (IO.userError "stale patch not rejected")
  for path in [".git/config","a/.GiT/hooks/post-checkout"] do
    let unsafeFiles := {old with files := old.files.push (← input path "forbidden")}
    let .error err ← Vnpm.Runtime.PatchRebase.run {} old unsafeFiles text.toUTF8 marker |
      throw (IO.userError "Git metadata imported")
    unless err.stderr.contains "EPATCHUNSAFE" do throw (IO.userError "wrong Git metadata diagnostic")
  IO.println "Patch update three-way merge, conflict, stale input and Git metadata checks passed."

end Tests.PatchRebase
