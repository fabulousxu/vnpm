import Vnpm.Config.Schema
import Vnpm.CLI.Result

namespace Vnpm.Config

inductive Source where
  | defaults | builtin | global | user | project | env | cli
  deriving Repr, BEq, DecidableEq, Inhabited

def Source.label : Source → String
  | .defaults => "default"
  | .builtin => "builtin"
  | .global => "global"
  | .user => "user"
  | .project => "project"
  | .env => "env"
  | .cli => "cli"

/-- Lookup order is independent of the order in which the files were discovered. -/
def priority : List Source := [.cli, .env, .project, .user, .global, .builtin, .defaults]

structure Layer where
  bindings : Bindings := []
  path : Option String := none
  raw : Option String := none
  pendingScope : Option String := none

/-- This is the result of opening a file, never a config binding. -/
inductive LogTarget where
  | file (path : String)
  | failed (dir : String)
  deriving Repr, BEq

structure Layers where
  atSource : Source → Layer := fun _ => {}
  logTarget : Option LogTarget := none

namespace Layers

def set (config : Layers) (source : Source) (layer : Layer) : Layers :=
  { config with atSource := fun s => if s = source then layer else config.atSource s }

def read (config : Layers) (source : Source) (key : String) : Option Value :=
  (config.atSource source).bindings.lookup key

/-- Only the installed tool may choose the version reported by its CLI.
    User and project bindings remain visible through ordinary config queries. -/
def toolVersion (config : Layers) : String :=
  match config.read .defaults "npm-version" with
  | some (.text v) => v
  | _ => CLI.npmVersion

def selectFrom (config : Layers) (key : String) : List Source → Option (Source × Value)
  | [] => none
  | source :: lower =>
    match config.read source key with
    | some value => some (source, value)
    | none => selectFrom config key lower

def find (config : Layers) (key : String) : Option (Source × Value) :=
  config.selectFrom key priority

def get (config : Layers) (key : String) : Option Value :=
  (config.find key).map Prod.snd

def flag (config : Layers) (key : String) : Bool :=
  config.get key == some (.flag true)

def string (config : Layers) (key : String) (fallback : String := "") : String :=
  match config.get key with
  | some (.text s) => s
  | some (.number n) => toString n
  | _ => fallback

def values (config : Layers) (key : String) : List Value :=
  match config.find key with
  | none => []
  | some (source, _) =>
    ((config.atSource source).bindings.filterMap fun (k, v) =>
      if k == key then some v else none).reverse.flatMap Value.values

def isGlobal (config : Layers) : Bool :=
  config.flag "global" || config.string "location" == "global"

end Layers

end Vnpm.Config
