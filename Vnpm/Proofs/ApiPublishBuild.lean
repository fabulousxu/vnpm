import Vnpm.Api.PublishBuild
import Vnpm.Proofs.ApiPublishProof

namespace Vnpm.Api.PublishBuild

open Config Registry Provenance

theorem projected {input : Json} {key value : String} (mem : (key,value) ∈ environment input) :
    ∃ raw, (key,raw) ∈ input.fields ∧ project key raw = some value := by
  obtain ⟨⟨k,v⟩,member,h⟩ := List.mem_filterMap.mp mem
  obtain ⟨str,hv,eq⟩ := Option.map_eq_some_iff.mp h
  cases eq
  exact ⟨v,member,hv⟩

theorem indicator_only {key : String} {v : Json} {value : String}
    (absent : key ∉ values) (ok : project key v = some value) :
    key ∈ indicators ∧ value = "1" := by
  simp [project,absent] at ok
  exact ⟨ok.1.1,ok.2.symm⟩

theorem no_token (input : Json) (key value : String)
    (secret : key = "ACTIONS_ID_TOKEN_REQUEST_TOKEN" ∨ key = "NPM_ID_TOKEN" ∨
      key = "CI_JOB_TOKEN" ∨ key = "NPM_TOKEN") : (key,value) ∉ environment input := by
  intro mem
  obtain ⟨raw,_,ok⟩ := projected mem
  have bounds : key ∉ values ∧ key ∉ indicators := by
    rcases secret with rfl|rfl|rfl|rfl <;> decide
  exact bounds.2 (indicator_only bounds.1 ok).1

theorem identity_redacted {input : Json} {key value : String}
    (secret : key = "SIGSTORE_ID_TOKEN" ∨ key = "ACTIONS_ID_TOKEN_REQUEST_URL")
    (mem : (key,value) ∈ environment input) : value = "1" := by
  obtain ⟨raw,_,ok⟩ := projected mem
  have absent : key ∉ values := by rcases secret with rfl|rfl <;> decide
  exact (indicator_only absent ok).2

theorem prerequisite {p : Submission.Plan} {env : Environment} {op : Json}
    (ok : requirements p env = .ok op) :
    Attestation.prerequisites env = .ok () ∧
    (p.options.access = .str "public" ∨ op = .str (visibility p)) := by
  cases h : Attestation.prerequisites env with
  | error => simp [requirements,h,Except.mapError,bind,Except.bind] at ok
  | ok u =>
    cases u
    simp only [requirements,h,Except.mapError,bind,Except.bind] at ok
    refine ⟨rfl,?_⟩
    split at ok
    · rename_i pub
      left
      have eq := beq_iff_eq.mp pub
      cases pa : p.options.access <;> simp_all [Json.string?]
    · cases ok
      exact Or.inr rfl

theorem certified {p : Submission.Plan} {env : Environment} {evidence out : Json}
    (ok : authorize p env evidence = .ok out) :
    Attestation.prerequisites env = .ok () ∧
    (p.options.access = .str "public" ∨ evidence = .bool true) ∧ out = .str (provider env) := by
  simp only [authorize,bound_success] at ok
  obtain ⟨req,start,next⟩ := ok
  obtain ⟨pre,allowed⟩ := prerequisite start
  split at next
  · contradiction
  · rename_i pass
    cases next
    refine ⟨pre,?_,rfl⟩
    rcases allowed with pub | rfl
    · exact Or.inl pub
    · right
      cases evidence <;> simp_all [Json.string?,affirmative]

theorem statement_subject {env : Environment} {s : Subject} {out : Json}
    (ok : signing env s = .ok out) :
    ∃ doc, build env s = some doc ∧ doc.get? "subject" = some (.arr [s.json]) ∧
      out = .arr [.str payloadType,.str doc.render] := by
  unfold signing at ok
  split at ok
  · contradiction
  · rename_i doc built
    cases ok
    exact ⟨doc,built,(generated built).2,rfl⟩

theorem signed_bytes {text : String} {bundle result : Json}
    (ok : receipt text bundle = .ok result) :
    (bundle.get "dsseEnvelope").text "payloadType" = payloadType ∧
    (bundle.get "dsseEnvelope").text "payload" = Binary.base64 text.toUTF8 ∧
    result = ((location bundle).map Json.str).getD .null := by
  simp only [receipt] at ok
  split at ok
  · rename_i h
    cases ok
    simpa using h
  · contradiction

end Vnpm.Api.PublishBuild
