import Vnpm.Api.Protocol
import Vnpm.Data.Space

namespace Vnpm.Api.ConfigHelp

/-- Width is measured in UTF-16 code units in the upstream formatter.
    The space before a word is inserted *after* deciding where to wrap. -/
def units (s : String) := s.foldl (fun n c => n + if c.toNat > 65535 then 2 else 1) 0

def width (columns : Nat) := min 80 (max 20 columns) - 5

def unindent (s : String) : String :=
  let first := ((s.splitOn "\n").drop 1).find? (·.startsWith " ")
  match first with
  | none => JS.trim s
  | some line =>
    let indentation := (line.takeWhile (· == ' ')).toString
    JS.trim (s.replace ("\n" ++ indentation) "\n")

structure Line where
  text : String
  lastWidth : Nat
  deriving Repr, DecidableEq

def step (cols : Nat) (line : Line) (word : String) : Line :=
  let size := units word
  if line.lastWidth > 0 && line.lastWidth + size > cols then
    ⟨line.text ++ "\n" ++ word,size⟩
  else
    ⟨line.text ++ " " ++ word,line.lastWidth + 1 + size⟩

def wrap (cols : Nat) (text : String) : String :=
  let words := ((unindent text).replace "\n" " ").splitOn " " |>.filter (· != "")
  match words with
  | [] => ""
  | w :: ws => (ws.foldl (step cols) ⟨w,units w⟩).text

def block (cols : Nat) (code : Bool) (text : String) : Bool × String :=
  if code || text.startsWith "```" then
    (!text.endsWith "```",text)
  else if text.startsWith "*" then
    let lines := (JS.trim (text.drop 1).toString).splitOn "\n* "
    (false, "* " ++ String.intercalate "\n* " (lines.map fun li =>
      (wrap cols li).replace "\n" "\n  "))
  else (false,wrap cols text)

def format (cols : Nat) (text : String) : String :=
  let (_,blocks) := (text.splitOn "\n\n").foldl (fun (code,acc) b =>
    let (next,result) := block cols code b
    (next,result :: acc)) (false,[])
  String.intercalate "\n\n" blocks.reverse

def notice (exported : Bool) : String := if exported then "" else
  "\nThis value is not exported to the environment for child processes.\n"

def render (cols : Nat) (key defVal typeDesc description : String)
    (deprecated exclusive : Option String) (exported : Bool) : String :=
  let warning := (deprecated.map (fun s => "* DEPRECATED: " ++ unindent s ++ "\n")).getD ""
  let excl := (exclusive.map ("\nThis config cannot be used with: `" ++ · ++ "`")).getD ""
  format (width cols) ("#### `" ++ key ++ "`\n\n* Default: " ++ unindent defVal ++
    "\n* Type: " ++ unindent typeDesc ++ "\n" ++ warning ++ "\n" ++ unindent description ++
    "\n" ++ excl ++ "\n" ++ notice exported)

def plan : Json → Result
  | .arr [.str columns,.str key,.str d,.str ty,.str desc,deprecated,exclusive,.bool exported] => do
    let some cols := columns.toNat? | throw invalid
    if deprecated != .null && deprecated.string?.isNone ||
        exclusive != .null && exclusive.string?.isNone then throw invalid
    return .str (render cols key d ty desc deprecated.string? exclusive.string? exported)
  | _ => .error invalid

end Vnpm.Api.ConfigHelp
