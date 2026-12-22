import Vnpm.Api.Protocol
import Vnpm.Lockfile.Spec

namespace Vnpm.Api.ArbResolution

open Lockfile.Legacy

inductive Base where
  | sourceRoot | root | archive | realpath
  deriving Repr, DecidableEq

def base (overridden virtual : Bool) (kind : String) : Base :=
  if overridden then (if virtual then .sourceRoot else .root)
  else if kind == "file" then .archive
  else .realpath

def choose (overridden virtual : Bool) (kind fetch : String) : Json :=
  match base overridden virtual kind with
  | .sourceRoot => .arr [.str "sourceReference",.str "root",.str "realpath"]
  | .root => .arr [.str "root",.str "realpath"]
  | .archive => .str (Config.Path.parent fetch)
  | .realpath => .arr [.str "realpath"]

def present (kind : String) (hosted auth secure wildcard : Bool)
    (fetch : String) (dest : Option String) : Json :=
  match format kind hosted wildcard with
  | .localPath => .arr [.str "file", .str (fileValue fetch dest)]
  | .hosted => .arr [.str "hosted", .str (if useHttps auth secure then "https" else "sshurl")]
  | .saved => .arr [.str "field",.str "saveSpec"]
  | .raw => .arr [.str "field",.str "raw"]
  | .requested => .arr [.str "field",.str "rawSpec"]

def plan : Json → Result
  | .arr [.str "base",.bool over,.bool virtual,.str kind,.str fetch] =>
    .ok (choose over virtual kind fetch)
  | .arr [.str "format",.str kind,.bool hosted,.bool auth,.bool secure,.bool wildcard,.str fetch,.null] =>
    .ok (present kind hosted auth secure wildcard fetch none)
  | .arr [.str "format",.str kind,.bool hosted,.bool auth,.bool secure,.bool wildcard,.str fetch,.str dest] =>
    .ok (present kind hosted auth secure wildcard fetch (some dest))
  | _ => .error invalid

end Vnpm.Api.ArbResolution
