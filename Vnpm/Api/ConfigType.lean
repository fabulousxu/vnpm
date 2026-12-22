import Vnpm.Api.Protocol
import Vnpm.Config.Umask
import Vnpm.SemVer.Version

namespace Vnpm.Api.ConfigType

open Config.Umask

/-- Preserve JavaScript's parseInt rounding for long valid tokens.
    JS receives only the validated digits and radix. -/
def token : Token → Json
  | .octal cs => .arr [.num 8,.str (String.ofList cs)]
  | .decimal cs => .arr [.num 10,.str (String.ofList cs)]

def permission (s : String) : Json :=
  ((classify s.toList).map token).getD .null

def mask : Json → Result
  | .arr [.str "text",.str s] => .ok (permission s)
  | .arr [.str "floor",.str s] => .ok (.bool (s.toNat?.any inRange))
  | _ => .error invalid

def version : Json → Result
  | .str s => .ok (((SemVer.valid s).map Json.str).getD .null)
  | _ => .error invalid

def descriptions : Json → Result
  | .null => .ok (.obj [
      ("semver",.str "full valid SemVer string"),
      ("Umask",.str "octal number in range 0o000..0o777 (0..511)"),
      ("url",.str "full url with \"http://\""),
      ("path",.str "valid filesystem path"),
      ("Number",.str "numeric value"),
      ("Boolean",.str "boolean value (true or false)"),
      ("Date",.str "valid Date string")])
  | _ => .error invalid

end Vnpm.Api.ConfigType
