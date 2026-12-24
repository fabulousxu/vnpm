import Vnpm.Config.WorkspaceDisk

namespace Vnpm.Workspaces.Pattern

/-- glob distinguishes a globstar in pattern position zero from one
    reached after a literal, a wildcard, or another matched segment. -/
structure Cursor where
  first : Bool
  rest : State
  deriving Repr, BEq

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
