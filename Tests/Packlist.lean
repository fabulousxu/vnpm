import Lean.Data.Json
import Vnpm.Runtime.Packlist
import Vnpm.Runtime.PackageOrder
import Vnpm.Runtime.Config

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
  | .ok selection =>
    let needsNode := selection.files.any (Vnpm.Archive.PackageOrder.needed .archive)
    let node ← if needsNode then do pure (← Runtime.context).nodeExe else pure ""
    let .ok files ← Runtime.PackageOrder.order node .archive selection.files id |
      throw (IO.userError "packlist collation failed")
    let ordered := {selection with files}
    return .arr #[Lean.toJson ordered.paths, Lean.toJson selection.warnings]

def patterns (input : String) : Lean.Json := Id.run do
  let rule :: names := input.splitOn "\x00" | return .null
  let tests := FilePattern.compile rule true
  return Lean.toJson (names.map (fun name => FilePattern.test tests name))

def ranges : IO Unit := do
  let rules := FilePattern.compile "dist/{a..c}/{03..01..-2}.js" true
  unless FilePattern.test rules "dist/a/03.js" && FilePattern.test rules "dist/c/01.js" &&
      !FilePattern.test rules "dist/a/02.js" && !FilePattern.test rules "dist/d/03.js" &&
      !FilePattern.test rules "dist/b/3.js" && Brace.sequence "-1..2" == some ["-1","0","1","2"] &&
      (Brace.sequence "2..x").isNone && Brace.sequence "0..100000" == some [] &&
      (FilePattern.compile "dist/{1..100001}").isEmpty do
    throw (IO.userError "package brace ranges, padding, bounds and invalid syntax")

def relative : IO Unit := do
  let dirs := #["lib","lib/sub","dir"]
  let matchesFile := fun pattern path =>
    Vnpm.Archive.PackageGlob.test (Vnpm.Archive.PackageGlob.compile dirs pattern) path false
  unless matchesFile "lib/./b" "lib/b" && matchesFile "lib/../config" "config" &&
      matchesFile "missing*/../config" "config" && matchesFile "lib/**/../b" "lib/b" &&
      matchesFile "lib/**/../config" "config" && !matchesFile "../config" "config" &&
      !matchesFile "dir/../../config" "config" && matchesFile "config/**" "config" &&
      !matchesFile "conf*/**" "config" && !matchesFile "lib/." "lib" do
    throw (IO.userError "files path segments and terminal recursive matches")

def groups : IO Unit := do
  let check := fun rule name => FilePattern.test (FilePattern.compile rule true) name
  unless check "lib/+(x|y).js" "lib/xyx.js" && !check "lib/+(x|y).js" "lib/.js" &&
      check "lib/!(x|y).js" "lib/xy.js" && !check "lib/!(x|y).js" "lib/y.js" &&
      check "lib/+(a|@(b|c))" "lib/abcb" && check "lib/*(a|b)" "lib/" &&
      check "lib/!(a|b)*" "lib/a" && !check "lib/!(a|b)*" "lib/aa" &&
      !check "lib/!(a)" "lib/x/y" && check "lib/x!(a|)z" "lib/xaz" &&
      !check "lib/x!(a|)z" "lib/xz" && check "lib/x!(|a)z" "lib/xbz" &&
      !check "lib/x!(|a)z" "lib/xaz" && check "lib/*(?(a))" "lib/aaa" do
    throw (IO.userError "package extglob choices, suffix exclusions and nullable repeats")

def run : IO Unit := do
  groups
  relative
  ranges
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
