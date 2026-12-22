import Vnpm.Api.ConfigCatalog
import Vnpm.Data.Space

namespace Vnpm.Api.ConfigProjection

def convert : List Char → List Char
  | '-' :: c :: rest =>
    if c.isLower then c.toUpper :: convert rest else '-' :: convert (c :: rest)
  | c :: rest => c :: convert rest
  | [] => []

def camel (key : String) : String := String.ofList (convert key.toList)

def lineBreak (c : Char) : Bool := ['\n','\r','\u2028','\u2029'].contains c

/-- Dot in the original selector does not span JS line terminators.
    A new '@' after a line break can begin a fresh match. -/
def registry (key : String) : Bool :=
  key.startsWith "//" ||
    (key.toLower.endsWith ":registry" &&
      (key.toList.reverse.takeWhile (!lineBreak ·)).contains '@')

inductive Target where
  | direct (name : String)
  | retry (name : String)
  | search (name : String) (defaultLimit : Bool)
  | convert (operation dest : String)
  | caches
  | colors
  deriving DecidableEq, Repr

def special : String → Option Target
  | "access" => some (.convert "access" "access")
  | "allow-scripts" => some (.convert "scripts" "allowScripts")
  | "cache" => some .caches
  | "cache-max" => some (.convert "max" "preferOnline")
  | "cache-min" => some (.convert "min" "preferOffline")
  | "cafile" => some (.convert "file" "ca")
  | "color" => some .colors
  | "description" => some (.search "" true)
  | "fetch-retries" => some (.retry "retries")
  | "fetch-retry-factor" => some (.retry "factor")
  | "fetch-retry-maxtimeout" => some (.retry "maxTimeout")
  | "fetch-retry-mintimeout" => some (.retry "minTimeout")
  | "fetch-timeout" => some (.direct "timeout")
  | "lockfile-version" => some (.convert "integer" "lockfileVersion")
  | "loglevel" => some (.convert "silent" "silent")
  | "maxsockets" => some (.direct "maxSockets")
  | "min-release-age" => some (.convert "age" "before")
  | "min-release-age-exclude" => some (.convert "exclusions" "minReleaseAgeExclude")
  | "noproxy" => some (.convert "proxy" "noProxy")
  | "progress" => some (.convert "progress" "progress")
  | "scope" => some (.convert "scope" "scope")
  | "script-shell" => some (.convert "shell" "scriptShell")
  | "searchexclude" => some (.search "exclude" true)
  | "searchlimit" => some (.search "limit" false)
  | "searchopts" => some (.search "opts" true)
  | "searchstaleness" => some (.search "staleness" true)
  | "strict-ssl" => some (.direct "strictSSL")
  | "tag" => some (.direct "defaultTag")
  | _ => none

def encode : Target → Json
  | .direct k => .arr [.str "copy",.str k]
  | .retry k => .arr [.str "retry",.str k]
  | .search k limit => .arr [.str "search",.str k,.bool limit]
  | .convert op k => .arr [.str op,.str k]
  | .caches => .arr [.str "cache",.obj [
      ("cache",.str "_cacache"),("npxCache",.str "_npx"),("tufCache",.str "_tuf")]]
  | .colors => .arr [.str "color",.obj [("color",.str "stdout"),("logColor",.str "stderr")]]

def field (key : String) : Json :=
  .arr [.str (camel key),.bool (registry key),((special key).map encode).getD .null]

def exclusions (values : List String) : List String :=
  (((values.flatMap (·.splitOn ",")).map JS.trim).filter (· != "")).eraseDups

def delimiter := "-----END CERTIFICATE-----"

def sections (raw : String) : List String :=
  ((raw.replace "\r\n" "\n").splitOn delimiter).filter (fun s => !(JS.trim s).isEmpty)

def certificates (raw : String) : List String :=
  (sections raw).map fun s => (s.dropWhile JS.whitespace).toString ++ delimiter

def plan : Json → Result
  | .arr [.str "keys",.arr rows] => do
    let some names := rows.mapM Json.string? | throw invalid
    return .arr (names.map field)
  | .arr [.str "exclude",.arr rows] => do
    let some values := rows.mapM Json.string? | throw invalid
    return ConfigCatalog.strings (exclusions values)
  | .arr [.str "ca",.str raw] => .ok (ConfigCatalog.strings (certificates raw))
  | .arr [.str "progress",.bool a,.bool b,.bool t] =>
    .ok (.bool (ConfigCatalog.terminal a b (if t then some "dumb" else none)))
  | _ => .error invalid

end Vnpm.Api.ConfigProjection
