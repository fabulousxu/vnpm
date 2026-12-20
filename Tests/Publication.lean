import Vnpm.Archive.Publication

namespace Tests.Publication

open Vnpm Vnpm.Archive Vnpm.Archive.Publication

def file (name contents : String) : IO Entry := do
  let .ok (some p) := path ("package/" ++ name) | throw (IO.userError name)
  return {path := p,bytes := contents.toUTF8,mode := 420}

def run : IO Unit := do
  let p := Json.obj [("name",.str "a"),("version",.str "v1.0.0"),("bin",.str "cli")]
  let manifest ← file "package.json" p.render
  let files := [manifest,← file "README.md" "before",← file "README.md" "after",← file "index.d.ts" ""]
  let .ok data := prepare files | throw (IO.userError "archive prepare")
  unless data.text "_id" == "a@v1.0.0" && data.text "version" == "1.0.0" &&
      data.text "readme" == "after" && data.text "types" == "./index.d.ts" &&
      (check files).isOk && warnings files data == ["a@1.0.0 No bin file found at cli"] do
    throw (IO.userError ("publication tar metadata " ++ data.render))
  for invalid in [[],manifest :: files,[← file "package.json" "{bad"],
      [← file "package.json" (p.set "private" (.bool true)).render],
      [← file "package.json" (p.set "packageExtensions" .null).render]] do
    if (check invalid).isOk then throw (IO.userError "accepted invalid publication")
  IO.println "Archive publication inputs, discovery and final policy passed."

end Tests.Publication
