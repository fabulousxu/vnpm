import Vnpm.Data.Uri
import Vnpm.Registry.Http

namespace Vnpm.Registry.Address

structure URL where
  scheme : String
  host : String
  path : String
  query : String
  deriving Repr, BEq

def URL.origin (u : URL) := u.scheme ++ "://" ++ u.host
def URL.format (u : URL) := u.origin ++ u.path ++ u.query

/-- HTTP origins are scheme and canonical host including any non-default
    port. Credentials in URLs and ambiguous authority characters are rejected. -/
def parse (raw : String) : Option URL := do
  guard (Http.safeUrl raw)
  let url ← Config.url? raw
  let scheme := (url.splitOn "://").headD ""
  let host := Http.authority url
  guard (Http.safeUrl url && !host.contains '%' && !host.toList.any Char.isWhitespace)
  let tail := ((url.drop (scheme.length + 3 + host.length)).takeWhile (· != '#')).toString
  let path := (tail.takeWhile (· != '?')).toString
  guard (path.startsWith "/")
  return ⟨scheme, host, Uri.normalizePath path true, (tail.drop path.length).toString⟩

def sameOrigin (a b : URL) : Bool := a.scheme == b.scheme && a.host == b.host

def resolve (base : URL) (raw : String) : Option URL := do
  guard (!raw.contains '\\' && Http.safeValue raw)
  let loc := (raw.trimAscii.toString.replace " " "%20")
  if loc.startsWith "//" then return ← parse (base.scheme ++ ":" ++ loc)
  let lead := (loc.takeWhile (fun (c : Char) => !"/?#".contains c)).toString
  if lead.contains ':' then return ← parse loc
  if loc.isEmpty || loc.startsWith "#" then return base
  if loc.startsWith "?" then return ← parse (base.origin ++ base.path ++ loc)
  if loc.startsWith "/" then return ← parse (base.origin ++ loc)
  let dir := String.intercalate "/" (base.path.splitOn "/").dropLast
  parse (base.origin ++ dir ++ "/" ++ loc)

end Vnpm.Registry.Address
