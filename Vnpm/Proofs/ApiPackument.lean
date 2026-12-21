import Vnpm.Api.Packument
import Vnpm.Proofs.ApiTransport

namespace Vnpm.Api.Packument

open Registry

theorem full_requested (f : Format) :
    f.complete = true ↔ f.before = true ∨ f.full = true ∨ f.signing = true := by
  simp [Format.complete,Format.cache,or_assoc]

theorem fallback_iff (d : Document) :
    d.retry.isSome = true ↔
      d.format.before = false ∧ d.format.full = false ∧ d.format.signing = false := by
  simp [Document.retry,full_requested]

theorem same_endpoint (d : Document) (r : Http.Request) (ok : d.retry = some r) :
    r.url = d.initial.url ∧ r.packageId = d.initial.packageId ∧
    ("accept",Metadata.fullDoc) ∈ r.headers ∧
    ("accept",Metadata.installDoc) ∈ d.initial.headers := by
  unfold Document.retry at ok
  split at ok
  · contradiction
  rename_i compact
  cases ok
  simp [Document.initial, Metadata.request,Metadata.headers,compact]

theorem key_stable (d : Document) (verify : Bool) :
    ({d with format := {d.format with signing := verify}} : Document).key = d.key := rfl

theorem separate_keys (a b : String) : Metadata.key a true ≠ Metadata.key b false := by
  intro h
  have head := congrArg (fun s : String => s.toList.head?) h
  simp [Metadata.key,String.toList_append] at head

theorem scoped_name (name registry version : String) (raw : String) (mode : Format) :
    (Document.initial ⟨⟨raw,some name,version⟩,registry,mode⟩).url =
      (registry.dropEndWhile (· == '/')).toString ++ "/" ++ name.replace "/" "%2f" := rfl

theorem permitted (d : Document) (data reply : Json)
    (ok : prepare d data = .ok reply) :
    ∃ p, Transport.prepare (d.input data) = .ok p ∧
      p.method = "GET" ∧ Submit.under p.base p.target = true ∧
      Address.sameOrigin p.base p.target = true ∧ d.initial.headers.all Http.safeHeader = true ∧
      reply = d.json (d.input data) p := by
  simp only [prepare,bound_success] at ok
  obtain ⟨p,valid,result⟩ := ok
  split at result
  · contradiction
  rename_i checked
  simp at checked
  obtain ⟨scope,origin⟩ := Transport.prepared_target _ _ valid
  cases result
  exact ⟨p,valid,checked.1,scope,origin,by simpa using checked.2,rfl⟩

theorem safe_headers (d : Document) (data : Json) (bad : d.initial.headers.all Http.safeHeader = false) :
    ∀ reply, prepare d data ≠ .ok reply := by
  intro reply ok
  obtain ⟨_,_,_,_,_,good,_⟩ := permitted d data reply ok
  simp [bad] at good

end Vnpm.Api.Packument
