import Vnpm.CLI.Launcher
import Vnpm.Runtime.Files

namespace Vnpm.Runtime.Launcher

open System Vnpm.CLI.Launcher

/-- Never pick the npm reference implementation when the native executable
    is tested inside a copy of its installation tree. The installation itself
    and the user-selected global prefix must be trusted against changes. -/
def matchesFile (path : FilePath) (expected : String) : IO Bool := do
  let .ok stat ← path.symlinkMetadata.toBaseIO | return false
  if stat.type != .file || stat.byteSize != expected.utf8ByteSize.toUInt64 then return false
  let .ok content ← (IO.FS.readFile path).toBaseIO | return false
  return content == expected

def launcher (root : String) : IO Bool := do
  unless ← matchesFile (scriptPath root) (include_str "../../bin/npm-cli.js") do return false
  matchesFile (FilePath.mk root / "bin" / "launcher.cjs") (include_str "../../bin/launcher.cjs")

def installedVersion (root : String) : IO String := do
  unless ← launcher root do return CLI.npmVersion
  let path := FilePath.mk root / "package.json"
  let .ok info ← path.symlinkMetadata.toBaseIO | return CLI.npmVersion
  unless info.type == .file && info.byteSize ≤ 1048576 do return CLI.npmVersion
  let .ok text ← (IO.FS.readFile path).toBaseIO | return CLI.npmVersion
  let .ok pkg := Json.parseFile text | return CLI.npmVersion
  return CLI.Launcher.version pkg

def scriptEntry (root : String) : IO String := do
  let verified ← (scriptRoots root).filterM fun path => do
    let entry ← launcher path
    let handler ← matchesFile (FilePath.mk path / "lib" / "cli" / "exit-handler.js")
      (include_str "../../lib/cli/exit-handler.js")
    return verifiedScript entry handler
  return script root verified

def resolve (cfg : Config.Layers) (paths : Config.Paths) (own : String)
    (cmd : Program) : IO String := do
  let installed ← (roots cfg paths).filterM fun root => do
    let .ok base ← (IO.FS.realPath paths.globalPrefix).toBaseIO | return false
    let .ok bin ← (IO.FS.realPath (FilePath.mk root / "bin")).toBaseIO | return false
    let expected := base / Config.Path.relative paths.globalPrefix root / "bin"
    unless bin == expected && (← launcher root) do return false
    let path : FilePath := executable root cmd
    let .ok stat ← path.symlinkMetadata.toBaseIO | return false
    return stat.type == .file
  return executable (select cfg paths own installed) cmd

end Vnpm.Runtime.Launcher
