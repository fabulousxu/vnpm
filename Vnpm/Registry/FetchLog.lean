import Vnpm.Registry.ResponseCache

namespace Vnpm.Registry.FetchLog

open Http

inductive CacheState where
  | none | hit | stale | skip | miss | updated | revalidated
  deriving Repr, DecidableEq, BEq

def CacheState.suffix : CacheState → String
  | .none => ""
  | .hit => " (cache hit)"
  | .stale => " (cache stale)"
  | .skip => " (cache skip)"
  | .miss => " (cache miss)"
  | .updated => " (cache updated)"
  | .revalidated => " (cache revalidated)"

/-- Cache decisions come from the actual lookup and storage policy. Ignore
    claims about the local cache in headers returned by a remote server. -/
def cacheState (req : Request) (r : Response) (prior fresh : Bool) : CacheState :=
  if !req.cache then .none
  else if r.cached then if fresh then .hit else .stale
  else if !ResponseCache.storable req r then .skip
  else if prior then .updated else .miss

inductive Event where
  | http (line : String)
  | notice (text : String)
  | detail (text : String)
  | warning (text : String)
  deriving Repr, DecidableEq

def attempt (verb url : String) (number : Nat) (reason : String) : Event :=
  .http ("fetch " ++ verb ++ " " ++ Config.redact url ++ " attempt " ++ toString number ++
    " failed with " ++ reason)

def line (verb : String) (r : Response) (elapsed : Nat) (state : CacheState) : String :=
  let kind := if state = .hit then "cache " else "fetch " ++ verb ++ " " ++ toString r.status ++ " "
  let retry := if r.attempts > 1 then " attempt #" ++ toString r.attempts else ""
  kind ++ Config.redact r.url ++ " " ++ toString elapsed ++ "ms" ++ retry ++ state.suffix

/-- Project the response into diagnostics without exposing its body, request
    credentials or response headers other than the public npm notice. -/
def complete (verb : String) (r : Response) (elapsed : Nat) (state : CacheState) : List Event :=
  let notice := if r.cached then [] else (r.headers.lookup "npm-notice").toList
  notice.map (fun s => .notice (Config.redact s)) ++ [.http (line verb r elapsed state)]

def document (key : String) (suffix : String) : Event :=
  .detail ("packumentCache " ++ Config.redact key ++ " " ++ suffix)

def lookup (key : String) (found : Bool) : Event :=
  document key (if found then "cache-hit" else "cache-miss")

def store (key : String) (doc : Json) (disposed := false) : Event :=
  let size := match doc.get "_contentLength" with
    | .num n => (Json.num n).render
    | _ => "null"
  document key ("set size:" ++ size ++ " disposed:" ++ toString disposed)

end Vnpm.Registry.FetchLog
