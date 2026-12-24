import Vnpm.Data.Inspect
import Vnpm.Package.Update

namespace Vnpm.Workspaces

/-- Map keys are compared before they are rendered for a command. In
    particular a numeric name and its spelling are distinct. Array and
    object names belong to a single normalized manifest. A separately
    loaded root is not the same reference as a directory entry. -/
inductive Key where
  | absent
  | null
  | text (s : String)
  | number (value : String)
  | flag (value : Bool)
  | reference (directory : Option String) (display json : String)
  deriving Repr, DecidableEq, Hashable

instance : Coe String Key := ⟨Key.text⟩

def Key.read (directory : Option String) : Option Json → Key
  | none => .absent
  | some .null => .null
  | some (.str s) => .text s
  | some (.num n) => .number n.render
  | some (.bool b) => .flag b
  | some v => .reference directory (Inspect.asString v) v.render

def Key.render : Key → String
  | .absent => "undefined"
  | .null => "null"
  | .text s | .number s | .reference _ s _ => s
  | .flag b => toString b

def Key.truthy : Key → Bool
  | .absent | .null => false
  | .text s => !s.isEmpty
  | .number n => n != "0"
  | .flag b => b
  | .reference .. => true

def Key.label (k : Key) : Option String :=
  if k.truthy then some k.render else none

def Key.root (pkg : Json) : Key := read none (pkg.get? "name")

def Key.child (directory fallback : String) (pkg : Json) : Key :=
  let name := pkg.get "name"
  if Package.Update.truthy name then read (some directory) (some name) else .text fallback

end Vnpm.Workspaces
