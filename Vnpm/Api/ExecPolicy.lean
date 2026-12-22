import Vnpm.Api.Protocol
import Vnpm.CLI.BuildLog

namespace Vnpm.Api.ExecPolicy

open Lifecycle ScriptIdentity

def required (strict ignore danger : Bool) : Bool :=
  strict && Review.enabled {ignore, bypass := danger}

def start : Json → Result
  | .arr [.bool strict,.bool ignore,.bool danger] => .ok (.bool (required strict ignore danger))
  | _ => .error invalid

private def dashed : List Char → Bool
  | '-' :: c :: rest => c.isDigit || dashed (c :: rest)
  | _ :: rest => dashed rest
  | [] => false

private def tarPath : List String → Bool
  | [] => false
  | seg :: rest =>
    (seg == "-" && (rest.head?.any fun file => dashed file.toList.tail)) ||
      (!seg.toList.any (fun c => ['\r','\n','\u2028','\u2029'].contains c) && tarPath rest)

/-- Fallback used for partial JS nodes. The registry URL shape only
    selects how to review the source. It never establishes its identity. -/
def tarShape (address : String) : Bool := Id.run do
  let some scheme := ["http://","https://"].find? (fun s => address.startsWith s) | return false
  let host :: name :: rest := ((address.dropPrefix scheme).toString.splitOn "/") | return false
  if host.isEmpty || name.toList.any (fun c => ['\r','\n','\u2028','\u2029'].contains c) then
    return false
  return tarPath (if name.isEmpty then rest.tail else rest)

def shape (registry : Option Bool) (resolved : String) (fallback : Bool) : Bool :=
  match registry with
  | some b => b
  | none => if resolved.isEmpty then fallback else tarShape resolved

def flag : Json → Except Error (Option Bool)
  | .null => .ok none
  | .bool b => .ok (some b)
  | _ => .error invalid

def edge : Json → Except Error (String × String)
  | .arr [.str name,.str spec] => .ok (name,spec)
  | _ => .error invalid

def inbound : Json → Except Error Inbound
  | .arr [.bool registry,.str src,.arr rows] => do
    return ⟨registry,← rows.mapM edge,src⟩
  | _ => .error invalid

structure Item where
  source : Subject
  pkg : Json
  name : String
  registry : Bool
  root : Bool
  workspace : Bool
  link : Bool
  inert : Bool
  disconnected : Bool

/-- Only use link fallback in the store if the caller has an actual,
    empty edge set. Omitted edge data is not evidence of emptiness. -/
def sources (s : Subject) (isEmpty : Bool) (known : Option Bool) : Subject :=
  if store s && (!isEmpty || (known.isNone && !s.registry)) then {s with links := []}
  else s

def item (home : String) : Json → Except Error Item
  | .arr [.str base,.str rootReal,.str path,.str realpath,.str name,pkg@(.obj _),
      direct,.bool version,.str address,.arr rows,.arr links,.bool emptyEdges,.bool inStore,
      .bool root,.bool workspace,.bool link,.bool bundled,.bool inert,.bool detached,.bool noLinks] => do
    if !base.startsWith '/' || !rootReal.startsWith '/' ||
        (!path.isEmpty && !path.startsWith '/') || path.contains '\x00' then throw invalid
    let known ← flag direct
    let edges ← rows.mapM edge
    let incoming ← links.mapM inbound
    if (emptyEdges && !edges.isEmpty) || (noLinks && !incoming.isEmpty) then throw invalid
    let s : Subject := {ctx := ⟨base,home⟩, rootReal, path, realpath, edges, inStore, bundled
                        resolved := address, registry := shape known address version, links := incoming}
    return {source := sources s emptyEdges known, pkg, name
            registry := shape known address true, root, workspace, link, inert
            disconnected := detached && noLinks}
  | _ => .error invalid

def pending (policy : Json.Fields) (i : Item) : Bool :=
  Review.included i.root i.workspace i.link i.source.bundled i.inert i.disconnected &&
    (AllowScripts.verdict i.source policy).isNone

def candidates : Json → Except Error (List Item)
  | .arr [.str home,.obj policy,.arr nodes] => do
    if !home.startsWith '/' then throw invalid
    return (← nodes.mapM (item home)).filter (pending policy)
  | _ => .error invalid

def row (i : Item) (events : Json.Fields) : Option String :=
  if events.isEmpty then none
  else
    let version := i.pkg.text "version"
    let suffix := if version.isEmpty then "" else "@" ++ version
    some ("  " ++ i.name ++ suffix ++ " (" ++ Review.describe events ++ ")")

def finish (rows : List String) : Result :=
  if rows.isEmpty then .ok .null
  else .error {code := "ESTRICTALLOWSCRIPTS"
               message := CLI.BuildLog.strictText rows CLI.BuildLog.oneOffHelp}

end Vnpm.Api.ExecPolicy
