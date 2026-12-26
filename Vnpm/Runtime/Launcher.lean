import Vnpm.Assets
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
  unless ← matchesFile (scriptPath root) Assets.npmEntry do return false
  matchesFile (FilePath.mk root / "bin" / "launcher.cjs") Assets.launcher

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
      Assets.exitHandler
    let startup ← matchesFile (FilePath.mk path / "lib" / "cli" / "validate-engines.js")
      Assets.validateEngines
    return verifiedScript entry handler startup
  return script root verified

/-- Linux effective-ID permission check. Neither the observations nor
    the path are stable against a concurrent change to the installation. -/
@[extern "vnpm_posix_executable"]
private opaque canExecute (path : @& String) : IO Bool

private def inspect (paths : Config.Paths) (cmd : Program) (root : String) :
    IO (Option Candidate) := do
  if root.contains '\x00' then return none
  let .ok base ← (IO.FS.realPath paths.globalPrefix).toBaseIO | return none
  let .ok bin ← (IO.FS.realPath (FilePath.mk root / "bin")).toBaseIO | return none
  let expected := base / Config.Path.relative paths.globalPrefix root / "bin"
  unless bin == expected do return none
  let common ← launcher root
  let npx ← if cmd == .npx then
      matchesFile (bin / "npx-cli.js") Assets.npxEntry
    else pure false
  let path : FilePath := executable root cmd
  let .ok stat ← path.symlinkMetadata.toBaseIO | return none
  let regular := stat.type == .file
  let runnable ← if regular then canExecute path.toString else pure false
  return some ⟨root, common, npx, regular, runnable⟩

def resolve (cfg : Config.Layers) (paths : Config.Paths) (own : String)
    (cmd : Program) : IO String := do
  let observed ← (roots cfg paths).filterMapM (inspect paths cmd)
  return target cfg paths own cmd observed

end Vnpm.Runtime.Launcher
