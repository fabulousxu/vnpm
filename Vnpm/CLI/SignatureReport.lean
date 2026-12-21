import Vnpm.Audit.Signatures
import Vnpm.CLI.Branch

namespace Vnpm.CLI.SignatureReport

open Vnpm.Audit.Signatures

def count (n : Nat) (status subject : String) (article := "a") :=
  if n == 1 then s!"1 package has {article} {status} {subject}"
  else s!"{n} packages have {status} {subject}s"

def rows (color : Bool) (list : List Checked) :=
  list.map fun x => paint color "31" "39" x.info.id ++ " (" ++ x.info.registry ++ ")"

def problems (color : Bool) (list : List Checked) (kind : Problem) :=
  let records := list.filter fun r => match r.verdict with
    | .error e => e.problem == kind
    | .ok _ => false
  if records.isEmpty then [] else
  let subject := if kind == .signature then "registry signature" else "attestation"
  let title := count records.length (paint color "91" "39" "invalid") subject "an"
  [title ++ ":",""] ++ rows color records ++ [""]

def lines (r : Report) (seconds : Nat) (color details : Bool) : List String := Id.run do
  let plural := if r.audited > 1 then "s" else ""
  let mut result := [s!"audited {r.audited} package{plural} in {seconds}s",""]
  let verified := paint color "1" "22" "verified"
  if r.signed > 0 then result := result ++ [count r.signed verified "registry signature",""]
  if r.attested > 0 then
    result := result ++ [count r.attested verified "attestation"]
    if !details then result := result ++ ["(use --json --include-attestations to view attestation details)"]
    result := result ++ [""]
  let missing := r.missing
  let invalid := r.invalid
  if !missing.isEmpty then
    let title := count missing.length (paint color "91" "39" "missing") "registry signature"
    result := result ++ [title ++ " but the registry is providing signing keys:",""] ++ rows color missing
  if !invalid.isEmpty then
    if !missing.isEmpty then result := result ++ [""]
    let subject := if invalid.length == 1 then "this package since it was" else "these packages since they were"
    result := result ++ problems color invalid .signature ++ problems color invalid .attestation ++
      [s!"Someone might have tampered with {subject} published on the registry!",""]
  return result

def render (r : Report) (seconds : Nat) (json color details : Bool) : Except String String :=
  if !r.supported then .error unsupported
  else if json then .ok ((r.json details).render "  ")
  else .ok (String.intercalate "\n" (lines r seconds color details))

end Vnpm.CLI.SignatureReport
