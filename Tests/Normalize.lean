import Vnpm.Package.Normalize

namespace Tests.Normalize

open Vnpm Vnpm.Package

def run : IO Unit := do
  -- @npmcli/package-json/lib/normalize.js, normalizeSteps and syncNormalize.
  let raw := Json.obj [("name", .str "app"), ("version", .str "1.2.3"), ("_tag", .str "x"),
    ("dependencies", .obj [("optional", .str "v")]),
    ("optionalDependencies", .obj [("optional", .str "v2")]), ("bundledDependencies", .bool true),
    ("bin", .str "./bin/app.js"), ("scripts", .obj [("test", .str "tap"), ("bad", .num 1)])]
  let file := Normalize.withBins raw
  let sync := Normalize.common raw true
  unless file.text "_id" == "app@1.2.3" && (file.get? "_tag").isNone && sync.text "_tag" == "x" &&
      (file.get? "dependencies").isNone && file.get "bundleDependencies" == .arr [.str "optional"] &&
      (file.get "bin").text "app" == "bin/app.js" && sync.text "bin" == "./bin/app.js" &&
      (file.get "scripts").fields == [("test", .str "tap")] do
    throw (IO.userError "file and in-memory package normalization")
  IO.println "Package-json normalization and optional dependency filtering passed."

end Tests.Normalize
