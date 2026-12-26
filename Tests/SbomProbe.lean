import Vnpm.Graph.Sbom.CycloneDX
import Vnpm.Graph.Sbom.Spdx
import Vnpm.Runtime.Stamp

/- Test-only bridge for test/lib/utils/sbom-{cyclonedx,spdx}.js. Those
   fixtures supply selected JS nodes directly, without an installation.
   Keep repeated nodes and out-of-set edges until the real formatter
   filters them. scripts/check_sbom.py covers selection through the CLI. -/
open Vnpm Vnpm.Graph

private def onFlag (row : Json) (key : String) := row.get key == .bool true

private def nodeOf (row : Json) : IO Node := do
  -- JS mocks carry packageName and version outside the optional manifest.
  -- Graph.Node reads these two identity fields from its package.
  let pkg := Json.obj (row.get "package").fields
  let pkg := (pkg.set "name" (row.get "packageName")).set "version" (row.get "version")
  let name := match (row.text "pkgid").splitOn "@npm:" with
    | [slot,_] => slot
    | _ => row.text "name" (row.text "packageName")
  let n := Node.create "/fixture" (row.text "slot") pkg (row.get "link").string?
  let n := {n with
    name, workspace := onFlag row "isWorkspace", resolved := row.text "resolved"
    integrity := row.text "integrity", parent := if onFlag row "inBundle" then some "@bundle" else none}
  unless n.pkgid == row.text "pkgid" && n.isRoot == onFlag row "isRoot" &&
      n.isLink == onFlag row "isLink" do
    throw (IO.userError ("unrepresentable SBOM node " ++ row.render))
  return n

private def edgeOf (src : String) (row : Json) : IO Edge := do
  let kind ← match row.text "kind" with
    | "" | "prod" => pure Kind.prod
    | "peer" => pure Kind.peer
    | "optional" => pure Kind.optional
    | "dev" => pure Kind.dev
    | other => throw (IO.userError ("unexpected SBOM edge " ++ other))
  return {name := row.text "dest", spec := "*", src, kind,
          dest := (row.get "dest").string?, problem := none}

private def selected (rows : List Json) (virtual : Bool) : IO Sbom.Inventory := do
  let items ← rows.mapM nodeOf
  let mut nodes : Graph.Map Node := {}
  let mut flags : Graph.Map Flags := {}
  let mut outgoing : Graph.Map (List Edge) := {}
  for row in rows, n in items do
    nodes := nodes.insert n.location n
    flags := flags.insert n.location {
      dev := onFlag row "dev", devOptional := onFlag row "devOptional"
      optional := onFlag row "optional", extraneous := onFlag row "extraneous"}
    outgoing := outgoing.insert n.location (← (row.get "edges").items.mapM (edgeOf n.location))
  -- A mock can mark even its selected root inBundle. In the graph, this
  -- fact comes from a bundling parent outside the selected node list.
  let bundled := (items.filter (·.parent.isSome)).map (Json.str ·.name)
  unless bundled.isEmpty do
    let pkg := Json.obj [("bundleDependencies", .arr bundled)]
    nodes := nodes.insert "@bundle" (Node.create "/fixture" "@bundle" pkg)
  let idx : Index := {
    opts := {root := "/fixture", home := "/home"}, nodes, slots := {}
    order := (items.map Node.location).eraseDups}
  let tree : Tree := {idx with outgoing, incoming := Tree.reverseEdges idx outgoing, flags}
  let ctx := Query.context tree virtual
  for row in rows, n in items do
    unless (Bundle.bundler tree n.location).isSome == onFlag row "inBundle" do
      throw (IO.userError "incorrect SBOM bundler projection")
    if n.workspace && (ctx.links[n.location]?.getD []).reverse.map Json.str != (row.get "links").items then
      throw (IO.userError "incorrect SBOM workspace link projection")
  match Sbom.validate ctx items with
  | .error e => throw (IO.userError e.message)
  | .ok inv => return inv

private def formatDocument (input : Json) : IO Json := do
  let format := input.text "format"
  let purpose := input.text "packageType" (if format == "cyclonedx" then "library" else "")
  let opts : Sbom.Options := {purpose, virtual := onFlag input "packageLockOnly"}
  let inv ← selected (input.get "items").items opts.virtual
  let stamp : Sbom.Stamp := ⟨← Runtime.uuid, ← Runtime.nowISO, input.text "version"⟩
  let output ← match format with
    | "cyclonedx" => pure Sbom.CycloneDX.output
    | "spdx" => pure Sbom.Spdx.output
    | _ => throw (IO.userError ("unexpected format " ++ format))
  match output inv opts stamp with
  | .error e => throw (IO.userError e.message)
  | .ok doc => return doc

def main : IO Unit := do
  let stream ← IO.getStdin
  repeat
    let line ← stream.getLine
    if line.isEmpty then break
    let .ok row := Json.parse line | throw (IO.userError "invalid SBOM input")
    IO.println (← formatDocument row).render
