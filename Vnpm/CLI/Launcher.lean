import Vnpm.Config.Layers
import Vnpm.Config.Paths

namespace Vnpm.CLI.Launcher

open Config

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

def scriptPath (root : String) : String :=
  Path.absolute root "bin/npm-cli.js"

def sourceRoot? (root : String) : Option String := do
  guard (root.endsWith "/.lake/build")
  return Path.parent (Path.parent root)

def scriptRoots (root : String) := root :: (sourceRoot? root).toList

/-- npm_execpath must work with both direct execution and `node "$npm_execpath"`
    in a staged installation. A standalone native pair has no JS wrapper. -/
def script (own : String) (verified : List String) : String :=
  match (scriptRoots own).find? (verified.contains ·) with
  | none => executable own .npm
  | some root => scriptPath root

end Vnpm.CLI.Launcher
