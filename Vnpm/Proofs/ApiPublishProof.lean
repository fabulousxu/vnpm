import Vnpm.Api.PublishProof
import Vnpm.Proofs.ApiSubmission
import Vnpm.Proofs.Provenance

namespace Vnpm.Api.PublishProof

open Registry Provenance Vnpm.Archive.Publication

theorem offline_block (generate supplied : Bool) :
    ∃ e, kind generate supplied true = .error e ∧ e.code = "ENOTCACHED" := ⟨_,rfl,rfl⟩

theorem conflict_block : kind true true false = .error conflict := rfl

theorem selection {generate supplied offline : Bool} {op : Json}
    (ok : kind generate supplied offline = .ok op) :
    offline = false ∧ ((generate = true ∧ supplied = false ∧ op = .str "generate") ∨
      (generate = false ∧ supplied = true ∧ op = .str "supplied")) := by
  cases offline <;> cases generate <;> cases supplied <;>
    simp [kind,Attestation.plan] at ok <;> simp_all

theorem measured_subject {p : Submission.Plan} {digest : ByteArray} {s : Subject}
    (ok : subjectOf p digest = .ok s) :
    p.release.spec.purl = .ok s.name ∧ s.sha512 = Binary.hex digest := by
  apply measured
  cases h : subject p.release digest <;> simp_all [subjectOf,Except.mapError]

theorem identified {p : Submission.Plan} {digest : ByteArray} {generate supplied offline : Bool}
    {packet : Wire.Packet} (ok : start p digest generate supplied offline = .ok packet) :
    offline = false ∧
    ∃ name, p.release.spec.purl = .ok name ∧
      packet.metadata.get? "subject" = some (Subject.mk name (Binary.hex digest)).json := by
  simp only [start,bound_success,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨op,sel,s,h,rfl⟩ := ok
  obtain ⟨name,hash⟩ := measured_subject h
  refine ⟨(selection sel).1,s.name,name,?_⟩
  simp only [Json.get_set_other (by decide : "subject" ≠ "kind"),Json.get_set]
  rw [← hash]

theorem matched {s : Subject} {bundle : Json} (ok : checked s bundle = .ok ()) :
    ∃ doc item, extract bundle = .ok doc ∧ (doc.get "subject").items = [item] ∧
      (item.get "name").string? = some s.name ∧
      ((item.get "digest").get "sha512").string? = some s.sha512 := by
  apply inspected
  cases h : inspect s bundle <;> simp_all [checked,Except.mapError]

theorem bound_document {p : Submission.Plan} {bundle : Json} {data sha1 sha512 : ByteArray}
    {entries : List Vnpm.Archive.Entry} {packet : Wire.Packet}
    (ok : attach p bundle data sha1 sha512 entries = .ok packet) :
    packet.metadata = p.json ∧
    (∃ doc item name, extract bundle = .ok doc ∧ (doc.get "subject").items = [item] ∧
      p.release.spec.purl = .ok name ∧ (item.get "name").string? = some name ∧
      ((item.get "digest").get "sha512").string? = some (Binary.hex sha512)) ∧
    ∃ doc, body entries p.release p.options (Submission.payload data sha1 sha512) = .ok doc ∧
      packet.body = (Provenance.attach doc p.release bundle).render.toUTF8 := by
  simp only [attach,bound_success,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨s,sub,⟨⟩,pass,doc,content,rfl⟩ := ok
  obtain ⟨name,hash⟩ := measured_subject sub
  obtain ⟨payload,item,decoded,single,same,correct⟩ := matched pass
  rw [hash] at correct
  refine ⟨rfl,⟨payload,item,s.name,decoded,single,name,same,correct⟩,doc,?_,rfl⟩
  cases h : body entries p.release p.options (Submission.payload data sha1 sha512) <;>
    simp_all [Except.mapError]

theorem attachments (doc : Json) (r : Publish.Release) (bundle : Json) :
    let parts := (Provenance.attach doc r bundle).get "_attachments"
    parts.get? (filename r) = some (attachment bundle) ∧
    parts.get? r.filename = (doc.get "_attachments").get? r.filename ∧
    (attachment bundle).get? "length" = some (.num (Utf16.length bundle.render)) := by
  refine ⟨inserted ..,preserved _ _ _ _ ?_,(serialized _).2⟩
  unfold Publish.Release.filename filename
  simp

end Vnpm.Api.PublishProof
