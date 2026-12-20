import Vnpm.Graph.Sbom.Inventory

namespace Vnpm.Graph.Sbom.CycloneDX

def refId (n : Node) : String :=
  (if n.packageName.isEmpty then "null" else n.packageName) ++ "@" ++ n.version

def dependency (inv : Inventory) (n : Node) : Json :=
  let ids := ((inv.edges n).map (fun pair => refId pair.2)).eraseDups
  .obj [("ref", .str (refId n)), ("dependsOn", .arr (ids.map Json.str))]

def properties (tree : Tree) (n : Node) : Json :=
  let f := tree.flagsAt n.location
  let flags := [("development", f.dev), ("private", n.pkg.get "private" == .bool true),
                ("extraneous", f.extraneous), ("bundled", (Bundle.bundler tree n.location).isSome)]
  .arr (flags.filterMap fun (key, on) => do
    guard on
    return .obj [("name", .str ("cdx:npm:package:" ++ key)), ("value", .str "true")])

def references (n : Node) : Json :=
  let refs := [("distribution", if n.isLink then "" else n.resolved),
               ("vcs", (n.pkg.get "repository").text "url"), ("website", n.pkg.text "homepage"),
               ("issue-tracker", (n.pkg.get "bugs").text "url")]
  .arr (refs.filterMap fun (kind, url) => do
    guard (!url.isEmpty)
    return .obj [("type", .str kind), ("url", .str url)])

def licenses (text : String) : Option Json := do
  guard (Package.License.expression text)
  let words := (text.replace "(" " ").replace ")" " " |>.splitOn " " |>.filter (!·.isEmpty)
  if words.any (fun w => ["AND", "OR"].contains w.toUpper) then
    return .arr [.obj [("expression", .str text)]]
  let some first := words.head? | none
  return .arr [.obj [("license", .obj [("id", .str (first.dropSuffix "+").toString)])]]

def algorithm : String → String
  | "sha1" => "SHA-1"
  | "sha256" => "SHA-256"
  | "sha384" => "SHA-384"
  | _ => "SHA-512"

def component (t : Tree) (n : Node) (purpose := "library") : Except Error Json := do
  let url ← purl t.opts n
  let f := t.flagsAt n.location
  let scope := if f.optional || f.devOptional then "optional" else "required"
  let author := match n.pkg.get "author" with
    | .obj fields => fields.lookup "name"
    | value => if Package.Update.truthy value then some value else none
  let description := (n.pkg.get? "description").filter Package.Update.truthy
  let base := Json.obj [("bom-ref", .str (refId n)), ("type", .str purpose),
    ("name", n.pkg.get "name"), ("version", .str n.version), ("scope", .str scope)]
  let base := (base.assign "author" author).assign "description" description
  let mut item := Json.obj (base.fields ++ [("purl", .str url), ("properties", properties t n),
    ("externalReferences", references n)])
  if !n.integrity.isEmpty then
    let (alg, digest) := checksum n.integrity
    item := item.set "hashes" (.arr [.obj [("alg", .str (algorithm alg)), ("content", .str digest)]])
  return item.assign "licenses" (licenses (license n.pkg))

def output (inv : Inventory) (o : Options) (stamp : Stamp) : Except Error Json := do
  let root ← component inv.tree inv.root o.purpose
  let children := inv.children refId
  let items ← children.mapM (fun n => component inv.tree n)
  let phase := if o.virtual then "pre-build" else "build"
  let tools := Json.obj [("vendor", .str "npm"), ("name", .str "cli"), ("version", .str stamp.toolVersion)]
  let metadata := Json.obj [("timestamp", .str stamp.time), ("lifecycles", .arr [.obj [("phase", .str phase)]]),
    ("tools", .arr [tools]), ("component", root)]
  return .obj [("$schema", .str "http://cyclonedx.org/schema/bom-1.5.schema.json"),
    ("bomFormat", .str "CycloneDX"), ("specVersion", .str "1.5"),
    ("serialNumber", .str ("urn:uuid:" ++ stamp.uuid)), ("version", .num ⟨1, 0⟩),
    ("metadata", metadata), ("components", .arr items),
    ("dependencies", .arr ((inv.root :: children).map (dependency inv)))]

end Vnpm.Graph.Sbom.CycloneDX
