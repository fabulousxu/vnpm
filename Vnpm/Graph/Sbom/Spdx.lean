import Vnpm.Graph.Sbom.Inventory

namespace Vnpm.Graph.Sbom.Spdx

def refId (n : Node) : String :=
  "SPDXRef-Package-" ++ ((n.packageName.dropPrefix "@").toString.replace "/" ".") ++ "-" ++ n.version

def fallback (s : String) := if s.isEmpty then "NOASSERTION" else s

def purpose : Kind → String
  | .peer => "PREREQUISITE_FOR"
  | .dev => "DEV_DEPENDENCY_OF"
  | .optional => "OPTIONAL_DEPENDENCY_OF"
  | _ => "DEPENDENCY_OF"

def relation (src dest kind : String) : Json :=
  .obj [("spdxElementId", .str src), ("relatedSpdxElement", .str dest), ("relationshipType", .str kind)]

def relationships (inv : Inventory) : List Json :=
  let targets := inv.nodes.filterMap (fun n => inv.tree.node? n.target)
  let edges := (unique Node.location targets).flatMap fun n =>
    ((inv.edges n).map (fun (e, dep) => relation (refId dep) (refId n) (purpose e.kind))).eraseDups
  let extras := inv.nodes.filterMap fun n => do
    guard (inv.tree.flagsAt n.location).extraneous
    return relation (refId n) (refId inv.root) (purpose .optional)
  relation "SPDXRef-DOCUMENT" (refId inv.root) "DESCRIBES" :: (edges ++ extras)

def item (inv : Inventory) (n : Node) (kind := "") : Except Error Json := do
  let url ← purl inv.tree.opts n
  let location := if n.workspace then
      (inv.links[n.location]?.getD []).getLast?.getD n.location
    else n.location
  let external := Json.obj [("referenceCategory", .str "PACKAGE-MANAGER"),
    ("referenceType", .str "purl"), ("referenceLocator", .str url)]
  let base := Json.obj [("name", n.pkg.get "name"), ("SPDXID", .str (refId n)),
    ("versionInfo", .str n.version), ("packageFileName", .str location)]
  let base := base.assign "description" ((n.pkg.get? "description").filter Package.Update.truthy)
  let base := if kind.isEmpty then base else base.set "primaryPackagePurpose" (.str kind.toUpper)
  let result := Json.obj (base.fields ++ [("downloadLocation", .str (fallback n.resolved)),
    ("filesAnalyzed", .bool false), ("homepage", .str (fallback (n.pkg.text "homepage"))),
    ("licenseDeclared", .str (fallback (license n.pkg))), ("externalRefs", .arr [external])])
  if n.integrity.isEmpty then return result
  let (alg, digest) := checksum n.integrity
  return result.set "checksums" (.arr [.obj [("algorithm", .str alg.toUpper), ("checksumValue", .str digest)]])

def output (inv : Inventory) (o : Options) (stamp : Stamp) : Except Error Json := do
  let spec ← parseSpec inv.tree.opts inv.root.pkgid
  if inv.nodes.any (·.packageName.isEmpty) then
    throw ⟨"", "Cannot read properties of null (reading 'replace')"⟩
  let name := spec.request.escapedName?.getD "undefined"
  let ns := "http://spdx.org/spdxdocs/" ++ name ++ "-" ++ inv.root.version ++ "-" ++ stamp.uuid
  let root ← item inv inv.root o.purpose
  let children ← (inv.children refId).mapM (fun n => item inv n)
  let creation := Json.obj [("created", .str stamp.time),
    ("creators", .arr [.str ("Tool: npm/cli-" ++ stamp.toolVersion)])]
  return .obj [("spdxVersion", .str "SPDX-2.3"), ("dataLicense", .str "CC0-1.0"),
    ("SPDXID", .str "SPDXRef-DOCUMENT"), ("name", .str inv.root.pkgid), ("documentNamespace", .str ns),
    ("creationInfo", creation), ("documentDescribes", .arr [.str (refId inv.root)]),
    ("packages", .arr (root :: children)), ("relationships", .arr (relationships inv))]

end Vnpm.Graph.Sbom.Spdx
