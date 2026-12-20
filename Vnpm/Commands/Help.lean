import Vnpm.CLI.Command
import Vnpm.CLI.Result
import Vnpm.Config.Layers
import Vnpm.Data.Glob
import Vnpm.Data.Json

namespace Vnpm.Help

structure Page where
  path : String
  sect : String
  title : String
  number : Nat
  deriving Repr, BEq

def parsePage (root sect file : String) : Option Page := do
  guard (sect.startsWith "man" && !(file.startsWith "."))
  let parts := file.splitOn "."
  guard (parts.length ≥ 2)
  let last := parts.getLast?.getD ""
  let ext := if last.toNat?.isSome then 1 else 2
  let number := parts[parts.length - ext]?.getD ""
  let valid := number.toNat?.isSome && parts.length > ext
  let ending := if valid then ext else 1
  let first := parts[parts.length - ending]?.getD ""
  guard (first.toList.head?.any Char.isDigit)
  let title := String.intercalate "." (parts.take (parts.length - ending))
  return ⟨root ++ "/man/" ++ sect ++ "/" ++ file, (sect.drop 3).toString, title,
    if valid then number.toNat?.getD 999 else 999⟩

def topics (args : List String) : Option String × List String :=
  match args with
  | first :: rest => if first.toNat?.isSome then (some first, rest) else (none, args)
  | [] => (none, [])

def topic (raw : String) : String :=
  let s := (CLI.resolve? raw).getD raw
  match s.splitOn ".json" with
  | x :: y :: rest => x ++ "-json" ++ String.intercalate ".json" (y :: rest)
  | _ => s

def eligible (sect : Option String) (pattern : String) (page : Page) : Bool :=
  (sect.isNone || sect == some page.sect) &&
    (Glob.segment pattern page.title || Glob.segment ("npm-" ++ pattern) page.title)

def sectionOrder (p q : Page) : Bool := p.number ≤ q.number

def select (sect : Option String) (raw : String) (pages : List Page) : Option Page :=
  let candidates := pages.filter (eligible sect (topic raw))
  ((candidates.mergeSort (fun p q => p.path <= q.path)).mergeSort sectionOrder).head?

private def hex (n : Nat) : Char := Char.ofNat (if n < 10 then n + 48 else n + 55)

def encodeURI (uri : String) : String := Id.run do
  let mut out := ""
  for byte in uri.toUTF8.data do
    let c := Char.ofNat byte.toNat
    if c.isAlphanum || ";,/?:@&=+$#-_.!~*'()".contains c then
      out := out.push c
    else
      out := ((out.push '%').push (hex (byte.toNat / 16))).push (hex (byte.toNat % 16))
  return out

def uri (root : String) (page : Page) : String :=
  let sect := match page.number with
    | 1 => "commands"
    | 5 => "configuring-npm"
    | 7 => "using-npm"
    | _ => "undefined"
  encodeURI s!"file:///{root}/docs/output/{sect}/{page.title}.html"

inductive Viewer where
  | print (url : String)
  | spawn (program : String) (args : List String)
  | browser (program url : String)
  deriving Repr, BEq

def viewer (cfg : Config.Layers) (root : String) (page : Page) : Viewer :=
  match cfg.string "viewer" with
  | "browser" =>
    let url := uri root page
    if cfg.get "browser" == some (.flag false) then .print url
    else .browser (cfg.string "browser" "xdg-open") url
  | "woman" => .spawn "emacsclient" ["-e", "(woman-find-file '" ++ page.path ++ "')"]
  | _ => .spawn "man" [page.path]

def printURL (json : Bool) (url : String) : CLI.Result :=
  let title := "help available at the following URL"
  .output <| if json then (Json.obj [("title", .str title), ("url", .str url)]).render "  "
    else title ++ ":\n" ++ url

end Vnpm.Help
