import Vnpm.Archive.StageDownload

namespace Tests.StageDownload

open Vnpm Archive Archive.StageDownload

def run : IO Unit := do
  let id := "1de6f3db-2ed9-4d72-b3dd-8f0e2b474a2f"
  let .ok (some path) := Archive.path "package/package.json" | throw (IO.userError "path")
  let file : Entry := {path,mode:=420,bytes:="{\"name\":\"@s/p\",\"version\":\"1\"}".toUTF8}
  let other := {file with source := some "other/package.json"}
  let .ok entry := select [other,file] | throw (IO.userError "expected exact tarball manifest")
  let .ok pkg := StageDownload.parse entry | throw (IO.userError "manifest")
  let r := report ⟨pkg,[]⟩ file.bytes "sha1" "sri"
  let .ok dest := destination r id | throw (IO.userError "path")
  unless dest.text == "s-p-1-" ++ id ++ ".tgz" && !(select [other]).isOk &&
      !(select [file,file]).isOk && !(StageDownload.parse {file with bytes := "{".toUTF8}).isOk &&
      !(destination {r with version := "v/../x"} id).isOk && !(destination r "../x").isOk do
    throw (IO.userError "staged archive selection")
  IO.println "Unique staged manifest, identifier and output confinement passed."

end Tests.StageDownload
