import Vnpm.Config.UrlHost

namespace Vnpm.Config.Url

/-- Split at the first delimiter. An empty query or fragment still
    contributes its delimiter to the serialized URL. -/
def cut (s : String) (sep : Char) : String × Option String :=
  let first := (s.takeWhile (· != sep)).toString
  if first.length == s.length then (first, none)
  else (first, some (s.drop (first.length + 1)).toString)

def query (isSpecial : Bool) : Option String → String
  | none => ""
  | some text => "?" ++ Uri.escape text (if isSpecial then "\"<>'" else "\"<>")

def fragment : Option String → String
  | none => ""
  | some text => "#" ++ Uri.escape text "\"<>`"

def encodePath (path : String) := Uri.escape path "\"<>^`{}"

def drive (s : String) : Bool :=
  match s.toList with
  | [a,b] => a.isAlpha && (b == ':' || b == '|')
  | _ => false

/-- The first drive is an anchor in a file URL. Do not let a parent
    segment pop it. A leading empty segment has no such privilege. -/
def fileStep (stack : List String) (part : String) : List String :=
  match Uri.dotPart true part with
  | "." => stack
  | ".." =>
    match stack with
    | [x] => if drive x then stack else []
    | xs => xs.tail
  | _ =>
    if stack.isEmpty && drive part then [(part.take 1).toString ++ ":"]
    else part :: stack

def filePath (path : String) : String :=
  let parts := (path.dropPrefix "/").toString.splitOn "/"
  let stack := parts.foldl fileStep []
  let last := Uri.dotPart true (parts.getLast?.getD "")
  let trail := if !stack.isEmpty && [".",".."].contains last then "/" else ""
  "/" ++ String.intercalate "/" stack.reverse ++ trail

def splitHost (s : String) : String × String :=
  let host := (s.takeWhile (· != '/')).toString
  (host, (s.drop host.length).toString)

def file (s : String) : Option String := do
  let (host, path) := if s.startsWith "//" then splitHost (s.drop 2).toString else ("",s)
  if drive host then return "//" ++ encodePath (filePath (host ++ path))
  guard (!host.contains '@')
  return "//" ++ (← hostPort "file" host) ++ encodePath (filePath path)

def userInfo (text : String) : String :=
  let (user,pass) := cut text ':'
  let encode := fun s => Uri.escape s "\"<>^`{}:;=@[\\]|"
  let pwd := pass.getD ""
  if user.isEmpty && pwd.isEmpty then ""
  else encode user ++ (if pwd.isEmpty then "" else ":" ++ encode pwd) ++ "@"

def authority (scheme raw : String) : Option String := do
  let parts := raw.splitOn "@"
  let last := parts.getLast?.getD ""
  let host ← hostPort scheme last
  if parts.length == 1 then return host
  guard (!host.isEmpty)
  return userInfo (String.intercalate "@" parts.dropLast) ++ host

/-- The non-hierarchical syntax keeps internal spaces and escapes only
    the final space before a query or fragment. -/
def opaquePath (path : String) : String :=
  let core := (path.dropSuffix " ").toString
  let escaped := String.intercalate " " ((core.splitOn " ").map (Uri.escape · ""))
  if path.endsWith " " then escaped ++ "%20" else escaped

def hierarchy (scheme path : String) : Option String := do
  let isSpecial := special scheme
  let path := if isSpecial then path.replace "\\" "/" else path
  if scheme == "file" then return ← file path
  if isSpecial || path.startsWith "//" then
    let after := if isSpecial then (path.dropWhile (· == '/')).toString else (path.drop 2).toString
    let (raw,tail) := splitHost after
    let host ← authority scheme raw
    let rest := if !isSpecial && tail.isEmpty then "" else encodePath (Uri.normalizePath tail true)
    return "//" ++ host ++ rest
  if path.startsWith "/" then
    let normalized := encodePath (Uri.normalizePath path true)
    return if normalized.startsWith "//" then "/." ++ normalized else normalized
  return opaquePath path

def trimControl (input : String) : String :=
  let outer := ((input.dropWhile (fun c : Char => decide (c.toNat ≤ 32))).dropEndWhile (fun c : Char => decide (c.toNat ≤ 32))).toString
  ((outer.replace "\n" "").replace "\r" "").replace "\t" ""

/-- nopt validates URL-typed options with URL.parse, retaining href.
    This function operates on text only, without resolving the address. -/
def option (input : String) : Option String := do
  let (scheme, some after) := cut (trimControl input) ':' | none
  guard (scheme.toList.head?.any Char.isAlpha &&
    scheme.toList.all (fun c => c.isAlphanum || "+-.".contains c))
  let scheme := scheme.toLower
  let (main,hash) := cut after '#'
  let (path,search) := cut main '?'
  return scheme ++ ":" ++ (← hierarchy scheme path) ++ query (special scheme) search ++ fragment hash

end Vnpm.Config.Url
