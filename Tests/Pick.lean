import Vnpm.Registry.Pick

namespace Tests.Pick

open Vnpm Registry Registry.Pick

def run : IO Unit := do
  -- npm-pick-manifest: default tag, strict avoidance and restricted staged versions.
  let raw := "{\"name\":\"sample\",\"versions\":{\"1.0.0\":{\"version\":\"1.0.0\"},\"2.1.0\":{\"version\":\"2.1.0\"}},\"dist-tags\":{\"latest\":\"1.0.0\"},\"policyRestrictions\":{\"versions\":{\"3.0.0\":{\"version\":\"3.0.0\"}},\"message\":\"blocked\"}}"
  let .ok doc := Json.parse raw | throw (IO.userError "packument fixture")
  let .ok normal := pick doc "*" | throw (IO.userError "default tag")
  let .ok alternate := pick doc "1.0.0" {avoid := "1.x", avoidStrict := true} |
    throw (IO.userError "strict avoidance")
  unless normal.text "version" == "1.0.0" && alternate.text "version" == "2.1.0" &&
      alternate.get "_outsideDependencyRange" == .bool true && alternate.get "_isSemVerMajor" == .bool true do
    throw (IO.userError "manifest ranking")
  let .error e := pick doc "3" | throw (IO.userError "policy-restricted package")
  unless e.code == "E403" && e.kind == some "range" do throw (IO.userError "forbidden diagnosis")
  -- npm-pick-manifest uses a stable sort in the absence of a preferred tag.
  -- The first two numeric identifiers round to one JS Number, but the
  -- first and third compare by their second identifiers.
  let keys := ["1.0.0-9007199254740992.1", "1.0.0-9007199254740993.2", "1.0.0-9007199254740992.3"]
  let versions := keys.map fun v => (v, Json.obj [("name", .str "p"), ("version", .str v)])
  let edge := Json.obj [("name", .str "p"), ("versions", .obj versions)]
  let .ok selected := pick edge ">=1.0.0-0" | throw (IO.userError "precision-sensitive ranking")
  unless selected.text "version" == keys.head! do throw (IO.userError "nontransitive precision tie")
  for n in [0, 1, 2, 32, 63, 64, 65, 127, 257, 1024] do
    let values := (List.range n).map fun i => (i * 31 % 19, i)
    let ordered := RunSort.order (fun a b => a.1 < b.1) values
    unless ordered == values.mergeSort (fun a b => a.1 ≤ b.1) do
      throw (IO.userError "unstable score order")
  unless ReleaseTime.millis "2024-01-01T03:00:00.125+03:00" == some 1704067200125 &&
      ReleaseTime.millis "1970-01-01" == some 0 && (ReleaseTime.millis "bad").isNone do
    throw (IO.userError "registry publication timestamp")
  unless Package.Platform.checkList "x64" ["!arm64"] &&
      !(Package.Platform.checkList "x64" ["x64", "!x64"]) do throw (IO.userError "platform deny list")
  IO.println "Registry version preferences, policy, cutoff timestamps and platform checks passed."

end Tests.Pick
