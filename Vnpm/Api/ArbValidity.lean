import Vnpm.Api.Protocol
import Vnpm.Graph.Validity

namespace Vnpm.Api.ArbValidity
open Graph.Validity

/-- Ask for fields only when their values can influence the outcome. For
    example a wildcard range must not inspect the child's version at all. -/
def action : String → Json
  | "range" => .arr [.str "check", .str "*"]
  | "version" => .arr [.str "check"]
  | "directory" => .arr [.str "link"]
  | "file" => .arr [.str "archive"]
  | "alias" => .arr [.str "target", .str "subSpec"]
  | "tag" => .arr [.str "sourceType", .str "resolved"]
  | "remote" => .arr [.str "same", .str "resolved", .str "fetchSpec"]
  | "git" => .arr [.str "repository"]
  | _ => .arr [.str "error", .str "Unsupported dependency type"]

def linkAction (install workspace link : Bool) : Json :=
  if install && !workspace then .bool (!link)
  else if link then .str "paths" else .bool false

def sameDirectory (cwd real fetch : String) : Bool :=
  let candidate : Graph.Candidate :=
    {name := "", isLink := true, realpath := Config.Path.absolute cwd real}
  directory false candidate (Config.Path.absolute cwd fetch)

def afterRepo (pin hasRange : Bool) : Json :=
  if hasRange then .str "version"
  else if pin then .bool true
  else .arr (lockFields.map Json.str)

/-- A non-string truthy version is still subject to construction of
    the requested range. Only ANY can reach the raw prerelease accessor. -/
def foreignVersion (rule : String) (loose := true) : Json :=
  match SemVer.Range.parse rule loose with
  | none => .bool false
  | some r => if r.alternatives.contains [] then .str "prerelease" else .str "invalid"

def plan : Json → Result
  | .arr [.str "request",.null] => .ok (.arr [.str "error",.str "Invalid dependency specifier"])
  | .arr [.str "request",.str kind] => .ok (action kind)
  | .arr [.str "foreign",.str rule] => .ok (foreignVersion rule)
  | .arr [.str "version",.str version,.str range] => .ok (.bool (satisfiesLoose version range))
  | .arr [.str "link",.bool install,.bool workspace,.bool link] =>
    .ok (linkAction install workspace link)
  | .arr [.str "paths",.str cwd,.str real,.str fetch] => .ok (.bool (sameDirectory cwd real fetch))
  | .arr [.str "file",.str resolved,.str fetch] => .ok (.bool (fileResolution resolved fetch))
  | .arr [.str "tag",.str kind] => .ok (.bool (kind == "remote"))
  | .arr [.str "pin",.str commit] => .ok (.bool (pinned commit))
  | .arr [.str "repo",.bool pin,.bool hasRange] => .ok (afterRepo pin hasRange)
  | .arr [.str "locked",.str commit,.str locked] => .ok (.bool (commitValid commit (some locked)))
  | _ => .error invalid

end Vnpm.Api.ArbValidity
