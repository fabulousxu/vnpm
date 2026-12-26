import Vnpm.CLI.Branch
import Vnpm.Config.CI
import Vnpm.Config.Paths
import Vnpm.Registry.ReleasePolicy

namespace Vnpm.CLI.UpdateNotifier

/-- A caller supplies the effective npm settings and the already resolved command. -/
structure Context where
  cfg : Config.Layers
  env : Config.Environment
  command : String
  argv : List String
  version : String
  node : String

/-- Read-only operations for a single check. Times are in milliseconds.
    The host supplies an uncached npm packument for the requested selector.
    It owns transport and scheduling. No timestamp is written by this check. -/
structure Host where
  now : IO Int
  modified : String → IO Int
  packument : String → IO Json

def selfUpdate (ctx : Context) : Bool :=
  ctx.cfg.isGlobal && (ctx.command == "install" || ctx.command == "update") &&
    ctx.argv.any fun arg => arg == "npm" || arg.startsWith "npm@"

def eligible (ctx : Context) : Bool :=
  ctx.cfg.flag "update-notifier" && !ctx.cfg.flag "offline" &&
    !selfUpdate ctx && !Config.CI.detect ctx.env

/-- The config cache is the parent of flatOptions.cache (_cacache). -/
def marker (cfg : Config.Layers) : String :=
  Config.Path.absolute (cfg.string "cache") "_update-notifier-last-checked"

def due (now : Int) (mtime : Option Int) : Bool :=
  mtime.all fun last => decide (last < now - 86400000)

def initial (current : SemVer.Version) (raw : String) : String :=
  if current.pre.isEmpty then "*" else "^" ++ raw

def category (current latest : SemVer.Version) : String × String :=
  if latest.major != current.major then ("major", "31")
  else if latest.minor != current.minor then ("minor", "33")
  else if latest.patch != current.patch then ("patch", "36")
  else ("prerelease", "36")

def banner (color : Bool) (current latest : SemVer.Version) (raw : String) : String :=
  let (kind, code) := category current latest
  let shade := paint color code "39"
  let blue := paint color "34" "39"
  let changelog := "https://github.com/npm/cli/releases/tag/v" ++ raw
  let install := paint color "4" "24" ("npm install -g npm@" ++ raw)
  String.intercalate "\n" ["",
    s!"New {shade kind} version of npm available! {shade current.format} -> {blue raw}",
    "Changelog: " ++ blue changelog, "To update run: " ++ install, ""]

inductive Decision
  | done (message : Option String)
  | retry
  deriving Repr, BEq

def decideVersion (color : Bool) (current : SemVer.Version) (spec raw : String) : Decision :=
  match SemVer.parse raw with
  | none => .done none
  | some latest =>
    match SemVer.cmp current latest with
    | .lt => .done (some (banner color current latest raw))
    | .gt => if spec == "*" then .retry else .done none
    | .eq => .done none

def select (ctx : Context) (current : SemVer.Version) (spec : String) (now : Int)
    (doc : Json) : Decision :=
  let options := Registry.ReleasePolicy.options ctx.cfg "npm" now ctx.node
  match Registry.Pick.pick doc spec options with
  | .error _ => .done none
  | .ok candidate => decideVersion ctx.cfg.logColor current spec (candidate.text "version")

private def check (ctx : Context) (host : Host) (current : SemVer.Version) (spec : String) :
    IO Decision := do
  let now ← host.now
  let stat ← (host.modified (marker ctx.cfg)).toBaseIO
  unless due now stat.toOption do return .done none
  let .ok doc ← (host.packument ("npm@" ++ spec)).toBaseIO | return .done none
  return select ctx current spec now doc

/-- The only retry is a fresh check of the installed release train.
    The command's exit handler, if any, decides whether to print a result. -/
def run (ctx : Context) (host : Host) : IO (Option String) := do
  unless eligible ctx do return none
  let some current := SemVer.parse ctx.version | return none
  match ← check ctx host current (initial current ctx.version) with
  | .done message => return message
  | .retry =>
    let .done message ← check ctx host current ("^" ++ ctx.version) | return none
    return message

end Vnpm.CLI.UpdateNotifier
