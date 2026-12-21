import Lean.Data.Json
import Vnpm.Runtime.Packlist

namespace Tests.Packlist

open Vnpm Vnpm.Archive.Packlist

def probe (input : String) : IO Lean.Json := do
  let .ok obj := Json.parse input | throw (IO.userError "bad packlist input")
  let opts : Options := {
    globalIgnore := obj.text "global"
    inherited := (obj.get "inherited").items.filterMap Json.string?}
  let pkg := Package.Normalize.withBins (obj.get "pkg")
  let result ← Runtime.Packlist.read (System.FilePath.mk (obj.text "dir")) pkg opts
  match result with
  | .error message => return .str message
  | .ok selection => return .arr #[Lean.toJson selection.paths, Lean.toJson selection.warnings]

def run : IO Unit := do
  -- npm-packlist processPackage: files, bin, strict rules, project patches.
  let inv : Inventory := {
    dirs := #["lib", "patches", "lib/sub"]
    files := #["lib/file.js", "lib/sub/y", "cli.js", "patches/a", "patches/b",
      "lib/.npmrc", "package.json", "README.md", ".npm-extension.mjs", "other"]
    ignores := (∅ : Std.HashMap String String).insert ".gitignore" "*.js\n"}
  let .ok data := Json.parse
    "{\"files\":[\"lib\",\"!lib/sub\",\"patches\"],\"bin\":{\"p\":\"cli.js\"},\"patchedDependencies\":{\"p\":\"patches/a\"}}" |
    throw (IO.userError "invalid packlist test manifest")
  let .ok picked := choose inv data | throw (IO.userError "failed to select files")
  unless picked.files == ["patches/b", "cli.js", "lib/file.js", "package.json", "README.md"] &&
      picked.warnings.map Prod.fst == ["patched-dependencies"] do
    throw (IO.userError s!"incorrect packlist {repr picked.files}")
  let .ok fallback := choose inv (.obj []) | throw (IO.userError "gitignore fallback")
  unless fallback.warnings.map Prod.fst == ["gitignore-fallback"] && !fallback.files.contains "cli.js" do
    throw (IO.userError "wrong ignore priority")
  for path in ["../x", ".git/config", "x/.NPMRC", "/tmp/x", "a/*", "node_modules/a", "a:b"] do
    if safeName path then throw (IO.userError s!"unsafe source path {path}")
  unless !(choose inv (.obj [("files", .arr [.bool true])])).isOk do
    throw (IO.userError "invalid files array accepted")
  IO.println "Directory packlist ordering, overrides, exclusions and diagnostics passed."

end Tests.Packlist
