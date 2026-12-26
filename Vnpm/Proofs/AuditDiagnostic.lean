import Vnpm.Arborist.AuditError

namespace Vnpm.Audit.Diagnostic

open Registry.Http (Response)

theorem optional_detects_error {ε α : Type} (report : Except ε α) :
    (select false report).map Option.isNone =
      .ok (match report with | .ok _ => false | .error _ => true) := by
  cases report <;> rfl

theorem required_preserves_result {ε α : Type} (report : Except ε α) :
    select true report = report.map some := by
  cases report <;> rfl

theorem uri_redacted (msg : String) (d : Details) :
    (Message.fields ⟨msg,some d⟩).lookup "uri" = some (.str (Config.redact d.uri)) := by
  rfl

theorem status_preserved (msg : String) (d : Details) :
    (Message.fields ⟨msg,some d⟩).lookup "statusCode" = some d.statusCode := by
  rfl

theorem response_iff (f : Failure) (r : Response) :
    f.response = some r ↔ f = .status r := by
  cases f <;> simp [Failure.response]

theorem header_origin (r : Response) (k : String) (v : Json) (h : (k,v) ∈ headerRows r) :
    (privateHeader k = false ∧ ∃ text, (k,text) ∈ r.headers) ∨
      (k = "x-fetch-attempts" ∧ v = .arr [.str (toString r.attempts)]) := by
  simp [headerRows, List.mem_eraseDups] at h
  rcases h with ⟨name,⟨⟨text,mem⟩,safe⟩,rfl,_⟩ | h
  · exact .inl ⟨safe,text,mem⟩
  · exact .inr h

theorem authoritative_count (r : Response) (v : Json) :
    ("x-fetch-attempts",v) ∈ headerRows r ↔ v = .arr [.str (toString r.attempts)] := by
  constructor
  · intro h
    rcases header_origin _ _ _ h with ⟨safe,_⟩ | ⟨_,n⟩
    · have p : privateHeader "x-fetch-attempts" = true := by decide
      rw [p] at safe
      contradiction
    · exact n
  · intro h
    simp [headerRows,h]

theorem headers_without_secrets (r : Response) (k : String) (v : Json)
    (protectedName : privateHeader k = true) (notCounter : k ≠ "x-fetch-attempts") :
    (k,v) ∉ headerRows r := by
  intro h
  rcases header_origin _ _ _ h with ⟨safe,_⟩ | ⟨eq,_⟩
  · rw [protectedName] at safe
    contradiction
  · exact notCounter eq

end Vnpm.Audit.Diagnostic

namespace Vnpm.Arborist.AuditError

open Config Registry.Http

theorem display_source (r : Response) (k v : String) (h : (k,v) ∈ (displayResponse r).headers) :
    publicHeader k = true ∧ ∃ x, (k,x) ∈ r.headers ∧ redact x = v := by
  simp [displayResponse,displayHeaders] at h
  obtain ⟨_,x,⟨mem,safe⟩,rfl,eq⟩ := h
  exact ⟨safe,x,mem,eq⟩

theorem masked_field (n : Nat) (rows : Json.Fields) (k : String) (v : Json)
    (mem : (k,v) ∈ rows) (hide : hidden k = true) :
    (redact k,Json.str "***") ∈ (safeBody (n+1) (.obj rows)).fields := by
  simp only [safeBody,Json.fields,List.mem_map]
  exact ⟨(k,v),mem,by simp [hide]⟩

theorem masked_head (n : Nat) (rows : Json.Fields) (k : String) (u v : Json)
    (hide : hidden k = true) :
    safeBody n (.obj ((k,u) :: rows)) = safeBody n (.obj ((k,v) :: rows)) := by
  cases n <;> simp [safeBody,hide]

theorem hidden_header (k : String) (h : Audit.Diagnostic.privateHeader k = true) :
    hidden k = true := by simp [hidden,h]

theorem literal_safe (s : String) (ch : Char) (h : ch ∈ (literal s).toList) :
    32 ≤ ch.toNat ∧ (ch.toNat < 127 ∨ 159 < ch.toNat) := by
  rw [literal, String.toList_map, List.mem_map] at h
  obtain ⟨c,_,rfl⟩ := h
  split
  · decide
  · next h => simp at h; omega

end Vnpm.Arborist.AuditError
