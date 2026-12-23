import Vnpm.Config.Schema
import Vnpm.Config.UrlOption

namespace Vnpm.Config

def urlKeys := ["registry", "proxy", "https-proxy", "init-author-url", "init.author.url"]

private def authority? (scheme authority : String) : Option String := do
  let pieces := authority.splitOn "@"
  let user := if pieces.length > 1 then String.intercalate "@" pieces.dropLast ++ "@" else ""
  let host := (pieces.getLast?.getD "").toLower
  guard (!host.isEmpty && !host.toList.any Char.isWhitespace)
  let port := if scheme == "https" then ":443" else if scheme == "http" then ":80" else ":21"
  if host.endsWith port then return user ++ (host.dropSuffix port).toString
  if host.contains ':' && !host.endsWith "]" then
    let value := (host.splitOn ":").getLast?.getD ""
    guard (value.isEmpty || value.toNat?.any (· ≤ 65535))
  return user ++ (host.dropSuffix ":").toString

/-- Common absolute URLs used by npm configuration. This is not a general WHATWG parser. -/
def url? (input : String) : Option String := do
  let text := input.trimAscii.toString
  let first :: rest := text.splitOn ":" | none
  guard (!rest.isEmpty && first.toList.head?.any Char.isAlpha &&
    first.toList.all (fun c => c.isAlphanum || "+-.".contains c))
  let scheme := first.toLower
  let after := String.intercalate ":" rest
  if !["https", "http", "ftp"].contains scheme then return scheme ++ ":" ++ after
  let after := after.replace "\\" "/"
  let address := (after.dropWhile (· == '/')).toString
  let host := (address.takeWhile (fun (c : Char) => !"/?#".contains c)).toString
  let authority ← authority? scheme host
  let tail := (address.drop host.length).toString.replace " " "%20"
  let slash := if tail.startsWith "/" then "" else "/"
  return scheme ++ "://" ++ authority ++ slash ++ tail

def checkedUrl? (key : String) (v : Value) : Option Value := do
  if !urlKeys.contains key then return v
  if (key == "proxy" || key == "https-proxy") && v == .null then return v
  if key == "proxy" && v == .flag false then return v
  if key.endsWith "url" && v == .text "" then return v
  let .text s := v | none
  return .text (← Url.option s)

end Vnpm.Config
