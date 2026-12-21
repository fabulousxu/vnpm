import Lean.Data.Json
import Vnpm.CLI.SignatureReport

namespace Tests.Signatures

open Vnpm Graph Audit.Signatures

def reg (scope : Option String) := if scope == some "@s" then "https://s.example/" else "https://example/"

def kind : String → Kind
  | "optional" => .optional
  | "peer" => .peer
  | "peerOptional" => .peerOptional
  | "dev" => .dev
  | _ => .prod

def bool (d : Json) (k : String) := d.get k == .bool true

def info (doc : Json) : Option String × Option Info := Id.run do
  let flags : Flags := {dev := bool doc "dev",peer := bool doc "peer",optional := bool doc "optional"}
  let edge : Edge := {src := "",name := doc.text "name",kind := kind (doc.text "kind")
                      spec := doc.text "spec",dest := some "dep"
                      problem := if bool doc "missing" then some .missing else none}
  let some spec := specification ⟨"/p","/home"⟩ edge | return (none,none)
  let n : Node := {Node.create "/p" "dep" doc with workspace := bool doc "workspace"}
  let base := reg spec.request.scope?
  let chosen := candidate edge spec base n flags ((doc.get "omit").items.filterMap Json.string?)
  return (some base,chosen)

def verdict (d : Json) : Checked :=
  let name := d.text "name"
  let info : Info := ⟨name,"1.0.0","node_modules/" ++ name,reg (Package.Name.scope? name),"dependencies"⟩
  let failure := fun problem => Except.error {
    problem,message := "failure",keyId := (d.get "keyid").string?,signature := some "sig"
    predicateType := (d.get "predicateType").string? : Failure}
  let status := match d.text "failure" with
    | "signature" => failure .signature
    | "attestation" => failure .attestation
    | _ =>
      let a : Attestations := ⟨d.get "attestations",(d.get "bundles").items⟩
      Except.ok {signed := bool d "signed",attestations := if bool d "attested" then some a else none : Verified}
  {info,supported := bool d "keys",integrity := (d.get "integrity").string?
   resolved := (d.get "resolved").string?,verdict := status}

def probe (raw : String) : Lean.Json := Id.run do
  let .ok d := Json.parse raw | return .null
  if let some (.arr records) := d.get? "checks" then
    let report : Report := ⟨records.map verdict⟩
    let output := CLI.SignatureReport.render report 7 (bool d "json") (bool d "color") (bool d "details")
    match output with
    | .error e => return .arr #[.str e]
    | .ok text => return .arr #[Lean.toJson report.exitCode.toNat,.str text]
  let (registry,record) := info d
  return .arr #[Lean.toJson registry,Lean.toJson (record.map fun i => i.json.render)]

def run : IO Unit := do
  let deps := Json.obj [("alias",.str "npm:@s/p@1"),("a",.str "file:../a"),("absent",.str "^2")]
  let root := Node.create "/p" "" (.obj [("dependencies",deps)])
  let alias := Node.create "/p" "node_modules/alias" (.obj [("name",.str "@s/p"),("version",.str "1.0.0")])
  let .ok tree := Tree.build {root := "/p",home := "/home"} [root,alias] |
    throw (IO.userError "signature inventory")
  let .ok scope := Audit.Bulk.scope tree [] {} | throw (IO.userError "signature scope")
  let .ok result := inventory scope reg | throw (IO.userError "inventory")
  let [found] := result.items | throw (IO.userError "selection")
  unless found.name == "@s/p" && found.registry == reg (some "@s") &&
      unique {} [found,{found with kind := "devDependencies"}] == [found] do
    throw (IO.userError "alias, scope or shared dependency")
  let unsigned : Checked := {info := found,supported := true,verdict := .ok {signed := false}}
  let failed := {unsigned with verdict := .error {problem := .signature,message := "invalid"}}
  let r : Report := ⟨[unsigned,failed]⟩
  unless r.supported && r.exitCode == 1 && r.invalid.length == 1 && r.missing.length == 1 &&
      r.signed == 0 && r.attested == 0 && r.verified.isEmpty do
    throw (IO.userError "classification")
  let unsupportedReport : Report := ⟨[{unsigned with supported := false}]⟩
  unless !unsupportedReport.supported && unsupportedReport.missing.isEmpty do
    throw (IO.userError "unsupported registry")

end Tests.Signatures
