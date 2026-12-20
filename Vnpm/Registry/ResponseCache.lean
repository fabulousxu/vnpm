import Vnpm.Registry.Http
import Vnpm.Cache.Index

namespace Vnpm.Registry.ResponseCache

open Http

def requestFields := ["accept-charset", "accept-encoding", "accept-language", "accept", "cache-control"]

def responseFields := ["cache-control", "content-encoding", "content-language", "content-type", "date",
  "etag", "expires", "last-modified", "link", "location", "pragma", "vary"]

def directives (headers : Headers) (key := "cache-control") : List String :=
  (((headers.lookup key).getD "").splitOn ",").map (·.trimAscii.toString.toLower)

def sensitive (name : String) : Bool :=
  let keys := ["authorization", "proxy-authorization", "cookie", "npm-otp"]
  keys.contains name || keys.contains name.toLower

def storable (req : Request) (res : Response) : Bool :=
  req.cache && res.status == 200 && !res.cached &&
    !(directives req.headers).contains "no-store" && !(directives res.headers).contains "no-store" &&
    !(directives res.headers "vary").any sensitive

def headerPairs (headers : Headers) (allowed : List String) : Json.Fields :=
  allowed.filterMap fun key => do
    guard (!sensitive key)
    let value ← headers.lookup key
    return (key, .str value)

def fields (headers : Headers) (allowed : List String) : Json :=
  Json.object (headerPairs headers allowed)

def metadata (req : Request) (res : Response) (time : Int) (previous := Json.null) : Json := Id.run do
  let vary := (directives res.headers "vary").filter (!·.isEmpty)
  let request := fields req.headers (requestFields ++ vary)
  let mut response := fields res.headers responseFields
  for key in responseFields do
    if let some value := (previous.get "resHeaders").get? key then
      response := response.setIfMissing key value
  let info := Json.obj [("time", .num ⟨time, 0⟩), ("url", .str req.url), ("reqHeaders", request),
    ("resHeaders", response), ("options", .obj [("compress", .bool true)])]
  return if [200, 304].contains res.status then info else info.set "status" (.num ⟨res.status, 0⟩)

def headersOf (info : Json) (key : String) : Headers :=
  (info.get key).fields.filterMap fun (name, v) => v.string?.map (name, ·)

def accept (headers : Headers) : List String :=
  ["accept", "accept-language", "accept-encoding"].map fun k =>
    let fallback := if k == "accept-encoding" then "identity" else "*/*"
    ((headers.lookup k).getD fallback).toLower.replace " " ""

def variant (a b : Cache.Entry) : Bool :=
  let x := a.metadata.getD .null
  let y := b.metadata.getD .null
  x.text "url" == y.text "url" &&
    accept (headersOf x "reqHeaders") == accept (headersOf y "reqHeaders") &&
    (x.get "options").get "compress" == (y.get "options").get "compress"

def valid (e : Cache.Entry) : Bool :=
  let info := e.metadata.getD .null
  e.active && (info.get "resHeaders").get? "content-encoding" != some .null

def compact (rows : List Cache.Entry) : List Cache.Entry :=
  rows.reverse.foldl (fun kept row =>
    if valid row && !kept.any (variant row) then row :: kept else kept) []

def compatible (req : Request) (e : Cache.Entry) : Bool :=
  let info := e.metadata.getD .null
  let headers := headersOf info "reqHeaders"
  valid e && e.key == Cache.requestKey req.url && info.text "url" == req.url &&
    (info.get "options").get "compress" != .bool false &&
    accept headers == accept req.headers &&
    ((directives (headersOf info "resHeaders") "vary").all fun key =>
      key != "*" && !sensitive key && headers.lookup key == req.headers.lookup key)

def lifetime (options : List String) (key : String) : Nat :=
  let seconds := (options.find? (·.startsWith (key ++ "="))).bind fun field =>
    (field.drop (key.length + 1)).toString.toNat?
  seconds.getD 0

def fresh (e : Cache.Entry) (now : Int) (onError := false) : Bool := Id.run do
  let info := e.metadata.getD .null
  let headers := headersOf info "resHeaders"
  let options := directives headers
  let ttl := if options.contains "no-cache" || options.contains "no-store" then 0
             else lifetime options "max-age"
  let seconds := ttl + (if onError then lifetime options "stale-if-error" else 0)
  let start := (info.get "time").render.toInt?.getD e.time
  return start <= now && now - start < Int.ofNat (seconds * 1000)

def reuseOnError (status : Nat) (entry : Cache.Entry) (now : Int) : Bool :=
  [500, 502, 503, 504].contains status && fresh entry now true

def validators (headers : Headers) : Headers :=
  [("etag", "if-none-match"), ("last-modified", "if-modified-since")].filterMap fun (key, target) =>
    (headers.lookup key).map (target, ·)

end Vnpm.Registry.ResponseCache
