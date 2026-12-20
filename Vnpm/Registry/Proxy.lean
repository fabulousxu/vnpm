import Vnpm.Registry.Address
import Vnpm.Config.Input
import Vnpm.Config.Layers

namespace Vnpm.Registry.Proxy

open Config Address

structure Settings where
  explicit : String := ""
  http : String := ""
  https : String := ""
  fallback : String := ""
  noProxy : List String := []

def settings (cfg : Layers) (env : Environment) : Settings :=
  let values := env.foldl (fun acc (k, v) => (k.toLower, v) :: acc) []
  let read := fun key => (values.lookup key).getD ""
  let skip := String.intercalate "," ((cfg.values "noproxy").map Value.render)
  -- The agent rechecks NO_PROXY when opening the socket, after the
  -- request-level exclusion check has already run.
  let skip := skip ++ "," ++ read "no_proxy"
  {explicit := cfg.string "https-proxy" (cfg.string "proxy")
   http := read "http_proxy", https := read "https_proxy", fallback := read "proxy"
   noProxy := ((skip.splitOn ",").map (·.trimAscii.toString)).filter (!·.isEmpty)}

def hostname (url : URL) : String :=
  if url.host.startsWith "[" then (url.host.splitOn "]").headD "" ++ "]"
  else (url.host.splitOn ":").headD ""

def domain (raw : String) := ((raw.splitOn ".").filter (!·.isEmpty)).reverse

def matchesHost (host rule : String) : Bool :=
  let suffix := domain rule
  !suffix.isEmpty && suffix.isPrefixOf (host.splitOn ".").reverse

def bypass (s : Settings) (url : URL) : Bool :=
  s.noProxy.any (matchesHost (hostname url) ·)

/-- @npmcli/agent gives HTTPS_PROXY priority even for HTTP destinations.
    HTTPS requests never fall back to HTTP_PROXY. -/
def select (s : Settings) (url : URL) : Option String :=
  if bypass s url then none else
    let choices := [s.explicit, s.https] ++ if url.scheme == "https" then [] else [s.http, s.fallback]
    choices.find? (!·.isEmpty)

def address (raw : String) : Option String := do
  guard (Http.safeValue raw && !raw.contains '\\')
  let url ← Config.url? raw
  let host := Http.authority url
  guard ((url.startsWith "http://" || url.startsWith "https://") && !host.isEmpty)
  guard (Http.safeValue url && !host.contains ' ')
  return url

end Vnpm.Registry.Proxy
