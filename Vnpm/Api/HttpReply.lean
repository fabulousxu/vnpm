import Vnpm.Api.Transport
import Vnpm.Registry.FetchLog

namespace Vnpm.Api.HttpReply

open Registry Address Transport

inductive Kind where
  | general | otp | ip | unknown
  deriving Repr, DecidableEq, BEq

def methods (raw : String) :=
  (raw.splitOn ",").mapIdx fun i s => if i == 0 then s.toLower else s.trimAsciiStart.toString.toLower

def classify (status : Nat) (auth : String) (hint : Bool) : Kind :=
  if status != 401 then .general
  else if auth.isEmpty then if hint then .otp else .general
  else if (methods auth).contains "ipaddress" then .ip
  else if (methods auth).contains "otp" then .otp
  else .unknown

def Kind.name : Kind → String
  | .general => "HttpErrorGeneral"
  | .ip => "HttpErrorAuthIPAddress"
  | .otp => "HttpErrorAuthOTP"
  | .unknown => "HttpErrorAuthUnknown"

def Kind.code (k : Kind) (status : Nat) :=
  match k with
  | .ip => "EAUTHIP"
  | .otp => "EOTP"
  | _ => "E" ++ toString status

def packageId (url : String) : Option String := do
  let parsed ← Address.parse url
  let tail := (parsed.path.drop 1).toString
  guard (!tail.startsWith "-")
  let parts := tail.splitOn "/"
  let key := if parts.contains "_rewrite" then
      (parts.dropWhile (· != "_rewrite")).tail.headD "undefined"
    else parts.getLast?.getD ""
  Uri.decode key

def Kind.message (k : Kind) (status : Nat) (reason method url auth detail : String) :=
  match k with
  | .ip => "Login is not allowed from your IP address"
  | .otp => "OTP required for authentication"
  | .unknown => "Unable to authenticate, need: " ++ auth
  | .general => s!"{status} {reason} - {method.toUpper} {url}" ++
    if detail.isEmpty || detail == "{}" then "" else " - " ++ detail

def failure (data : Json) : Result := do
  let some status := (data.text "status").toNat? | throw invalid
  let auth := data.text "challenge"
  let k := classify status auth (populated data "hint")
  let url := data.text "url"
  let id := (packageId url).map Json.str
  let msg := k.message status (data.text "reason") (data.text "method") url auth (data.text "detail")
  return .arr [.str k.name,.str (k.code status),.str msg,id.getD .null,.bool (k == .otp)]

def cacheState : String → FetchLog.CacheState
  | "hit" => .hit
  | "skip" => .skip
  | "miss" => .miss
  | "updated" => .updated
  | "revalidated" => .revalidated
  | "stale" => .stale
  | _ => .none

def report (data : Json) : Result := do
  let some elapsed := (data.text "elapsed").toNat? | throw invalid
  let some status := (data.text "status").toNat? | throw invalid
  let attempts := ((data.text "attempts").toNat?).getD 1
  let res : Http.Response := {url := data.text "url",status,attempts,reason := "",headers := [],body := {}}
  let state := cacheState (data.text "cache")
  let line := FetchLog.line (data.text "method").toUpper res elapsed state
  let label := if state == .hit then "cache" else "fetch"
  return .arr [.str label,.str (line.drop (label.length+1)).toString]

def routeAllowed (data : Json) (p : Prepared) (target : URL) : Bool :=
  let fields := (data.get "fields").items.filterMap Json.string?
  Submit.under p.base target && decide (select fields (populated data "force") target = p.identity)

def redirectedMethod (method : String) (status : Nat) :=
  if status == 303 || (method == "POST" && [301,302].contains status) then "GET" else method

def authorize (data : Json) (p : Prepared) (source target : URL) (method : String) (status : Nat) : Result :=
  if routeAllowed data p source && routeAllowed data p target then
    .ok (.arr [.str target.format,.str (redirectedMethod method status)])
  else .error {code := "EUNSAFEREDIRECT",message := "Refusing registry redirect outside its credential scope"}

def redirect (data : Json) : Result := do
  let some status := (data.text "status").toNat? | throw invalid
  let some hops := (data.text "hops").toNat? | throw invalid
  if !Redirect.follows status then return .null
  let original := data.get "input"
  let p ← prepare original
  let url := data.text "url"
  let some source := Address.parse url | throw badUrl
  let some location := (data.get "location").string? |
    throw {
      name := "FetchError",code := "EINVALIDREDIRECT",message := "redirect location header missing for: " ++ Config.redact url,
      details := [("type",.str "no-location")]}
  if hops >= 20 then
    throw {
      name := "FetchError",code := "EMAXREDIRECT",message := "maximum redirect reached at: " ++ Config.redact url,
      details := [("type",.str "max-redirect")]}
  let some target := Address.resolve source location | throw badUrl
  authorize original p source target (data.text "method") status

end Vnpm.Api.HttpReply
