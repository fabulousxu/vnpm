import Vnpm.Config.Layers
import Vnpm.Config.Paths
import Vnpm.Data.Json
import Vnpm.SemVer.Version

namespace Vnpm.CLI.Launcher

open Config

/-- A private vnpm release advertises the compatibility baseline. A build
    installed under the original package name reports its own canonical
    SemVer version, including any prerelease and build metadata. -/
def version (pkg : Json) : String := Id.run do
  if pkg.text "name" != "npm" then return npmVersion
  let candidate := pkg.text "version"
  let some v := SemVer.parse candidate | return npmVersion
  if v.full != candidate then return npmVersion
  return candidate

inductive Program where
  | npm
  | npx
  deriving BEq, Repr, DecidableEq

def program (arg : String) : Program := if arg == "npx" then .npx else .npm

def Program.executable : Program → String
  | .npm => "vnpm"
  | .npx => "vnpx"

/-- A prefix can change executables, so neither a project prefix nor
    user/global config paths selected by the project may provide it. -/
def trusted (cfg : Layers) : Bool :=
  ["prefix", "userconfig", "globalconfig"].all fun key => (cfg.read .project key).isNone

def roots (cfg : Layers) (paths : Paths) : List String :=
  if !trusted cfg || !paths.globalPrefix.startsWith "/" then []
  else ["node_modules/vnpm", "lib/node_modules/vnpm"].map (Path.absolute paths.globalPrefix)

def executable (root : String) (cmd : Program) : String :=
  Path.absolute root ("bin/" ++ cmd.executable)

def select (cfg : Layers) (paths : Paths) (own : String)
    (installed : List String) : String :=
  ((roots cfg paths).find? (installed.contains ·)).getD own

/-- Observations for a resolved bin directory in the selected global
    prefix. The launcher field covers npm-cli.js and the common bridge.
    The npx wrapper is only required when running vnpx. -/
structure Candidate where
  root : String
  launcher : Bool
  npxEntry : Bool
  regular : Bool
  runnable : Bool
  deriving Repr, DecidableEq

def Candidate.ready (c : Candidate) (cmd : Program) : Bool :=
  c.launcher && (cmd == .npm || c.npxEntry) && c.regular && c.runnable

def installed (observed : List Candidate) (cmd : Program) : List String :=
  (observed.filter (·.ready cmd)).map Candidate.root

/-- The configuration determines the search order, even if the filesystem
    observations arrive in a different order. -/
def target (cfg : Layers) (paths : Paths) (own : String)
    (cmd : Program) (observed : List Candidate) : String :=
  executable (select cfg paths own (installed observed cmd)) cmd

def scriptPath (root : String) : String :=
  Path.absolute root "bin/npm-cli.js"

def sourceRoot? (root : String) : Option String := do
  guard (root.endsWith "/.lake/build")
  return Path.parent (Path.parent root)

def verifiedScript (entry handler startup : Bool) : Bool := entry && handler && startup

def scriptRoots (root : String) := root :: (sourceRoot? root).toList

/-- npm_execpath must work with both direct execution and `node "$npm_execpath"`
    in a staged installation. A standalone native pair has no JS wrapper. -/
def script (own : String) (verified : List String) : String :=
  match (scriptRoots own).find? (verified.contains ·) with
  | none => executable own .npm
  | some root => scriptPath root

end Vnpm.CLI.Launcher
