import Vnpm.Config.WorkspaceDisk
import Vnpm.Data.Nfkd

namespace Vnpm.Workspaces.Pattern

/-- glob distinguishes a globstar in pattern position zero from one
    reached after a literal, a wildcard, or another matched segment. -/
structure Cursor where
  first : Bool
  rest : State
  deriving Repr, BEq

/-- Node's scandir reads siblings in byte order. For valid UTF-8 this
    is scalar order. path-scurry then prepends each entry to the list. -/
def siblings {α : Type} (entries : List α) (name : α → String) : List α :=
  entries.mergeSort fun a b => name a <= name b

/-- Literal path components are looked up before wildcard enumeration.
    path-scurry reuses their first spelling under NFKD. -/
def literals (states : List Cursor) : List String :=
  states.filterMap fun s => match s.rest with
    | .literal name :: _ => some name
    | _ => none

def normalized (names : List String) : Std.HashMap String String :=
  Std.HashMap.ofList (names.reverse.map fun s => (JS.Nfkd.normalize s,s))

def scans (states : List Cursor) : Bool :=
  states.any fun s => match s.rest with
    | .literal _ :: _ | [] => false
    | _ => true

/-- The first equivalent entry in byte order promotes a provisional
    child. Reading the cached path still uses the spelling supplied by
    the literal. Only use directory entries returned by readDir. -/
def enumerate {α : Type} (states : List Cursor) (entries : List α) (name : α → String) : List α :=
  let ordered := siblings entries name
  let direct := literals states
  if direct.isEmpty then ordered else
  let reserved := normalized direct
  let initial := normalized (ordered.map name)
  let exact := Std.HashMap.ofList (ordered.map fun e => (name e,e))
  let preferred := direct.eraseDups.filterMap fun s =>
    if reserved[JS.Nfkd.normalize s]? == some s then exact[s]? else none
  let later := if !scans states then [] else ordered.filter fun e =>
    let s := name e
    let k := JS.Nfkd.normalize s
    !reserved.contains k || (initial[k]? != some s && reserved[k]? != some s)
  later ++ preferred.reverse

def start (states : List State) : List Cursor := states.map (Cursor.mk true)

/-- A leading globstar cannot consume a symlink. A later globstar may
    consume the link once, after which only the next pattern may apply.
    In both cases the zero-step alternative can explicitly name the link. -/
def follow (link : Bool) (name : String) : Bool → State → List Cursor
  | _, [] => []
  | first, .recursive :: rest =>
    let more :=
      if !visible name then []
      else if !link then [⟨first,.recursive :: rest⟩]
      else if first then []
      else [⟨false,rest⟩]
    more ++ follow link name false rest
  | _, head :: rest =>
    if head.accepts name then [⟨false,rest⟩] else []

def visit (states : List Cursor) (name : String) (link : Bool) : List Cursor :=
  if name == "node_modules" then []
  else (states.flatMap fun s => follow link name s.first s.rest).eraseDups

def matched (states : List Cursor) := acceptsDirectory (states.map Cursor.rest)

def deeper (states : List Cursor) := states.filter (!·.rest.isEmpty)

end Vnpm.Workspaces.Pattern
