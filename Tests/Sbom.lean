import Vnpm.Commands.Sbom

namespace Tests.Sbom

open Vnpm Graph Graph.Sbom

def run : IO Unit := do
  -- test/lib/commands/sbom.js: missing vs optional, duplicate nodes, license and checksum output.
  let pkg := Json.obj [("name", .str "demo"), ("version", .str "1.0.0"),
    ("dependencies", .obj [("x", .str "^1")])]
  let .ok tree := Tree.build {root := "/p", home := "/home"} [Node.create "/p" "" pkg] |
    throw (IO.userError "sbom graph")
  let .error problem := inventory tree {} | throw (IO.userError "missing required dependency accepted")
  unless problem == ⟨"ESBOMPROBLEMS", "missing: x@^1, required by demo@1.0.0"⟩ do
    throw (IO.userError "sbom missing dependency report")
  let extra := (pkg.erase "dependencies").set "optionalDependencies" (pkg.get "dependencies")
  let .ok complete := Tree.build {root := "/p", home := "/home"} [Node.create "/p" "" extra] |
    throw (IO.userError "sbom optional graph")
  let .ok inv := inventory complete {} | throw (IO.userError "missing optional dependency")
  let stamp : Stamp := ⟨"sample-id", "sample-time", "1.0"⟩
  let .ok spdx := Spdx.output inv {} stamp | throw (IO.userError "SPDX")
  let .ok cdx := CycloneDX.output inv {} stamp | throw (IO.userError "CycloneDX")
  unless (spdx.get "relationships").items.length == 1 && (cdx.get "components").items.isEmpty &&
      cdx.text "serialNumber" == "urn:uuid:sample-id" do throw (IO.userError "SBOM document scope")
  unless checksum "sha512-AQID?x" == ("sha512", "010203") &&
      checksum "sha1-YWJjZA==" == ("sha1", "61626364") do throw (IO.userError "SBOM hash representation")
  let bytes := ByteArray.mk (Array.replicate 16 0)
  unless Runtime.uuid4 bytes == some "00000000-0000-4000-8000-000000000000" &&
      (Runtime.uuid4 ByteArray.empty).isNone do throw (IO.userError "UUID version and variant")
  IO.println "SBOM required and optional dependencies, output metadata and checksum display passed."

end Tests.Sbom
