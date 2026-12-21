import Vnpm.Api.Transport
import Vnpm.Proofs.ApiMembership

namespace Vnpm.Api.Transport

open Registry Address

theorem bearer_iff (token encoded user secret : Bool) :
    choose token encoded user secret = .bearer ↔ token = true := by
  simp [choose]
  split <;> simp_all
  split <;> simp_all

theorem basic_iff (token encoded user secret : Bool) :
    choose token encoded user secret = .basic ↔ token = false ∧ encoded = true := by
  cases token <;> cases encoded <;> cases user <;> cases secret <;> decide

theorem pair_iff (token encoded user secret : Bool) :
    choose token encoded user secret = .pair ↔
      token = false ∧ encoded = false ∧ user = true ∧ secret = true := by
  cases token <;> cases encoded <;> cases user <;> cases secret <;> decide

theorem certificate_pair (fields : List String) (key : String) :
    (inspect fields key).certificate = true ↔
      key ++ "certfile" ∈ fields ∧ key ++ "keyfile" ∈ fields := by
  simp [inspect]

theorem chosen_first (fields keys : List String) (choice : Choice) (h : first fields keys = some choice) :
    choice.present = true ∧ ∃ before after,
      keys = before ++ choice.key :: after ∧
      (∀ k ∈ before, (inspect fields k).present = false) ∧ choice = inspect fields choice.key := by
  induction keys with
  | nil => simp [first] at h
  | cons k rest ih =>
    by_cases present : (inspect fields k).present = true
    · simp [first,present] at h
      subst choice
      exact ⟨present,[],rest,rfl,by simp,rfl⟩
    · have tail : first fields rest = some choice := by simpa [first,present] using h
      obtain ⟨used,front,back,shape,rejected,spec⟩ := ih tail
      refine ⟨used,k :: front,back,by rw [shape]; rfl,?_,spec⟩
      intro j member
      rcases List.mem_cons.mp member with rfl | tail
      · simpa using present
      · exact rejected _ tail

theorem selected_key (fields : List String) (force : Bool) (url : URL) (choice : Choice)
    (ok : select fields force url = some choice) :
    (∃ key ∈ Credentials.keys url, choice.key = key ++ ":") ∨
      (force = true ∧ choice.key = "") := by
  obtain ⟨_,front,back,shape,_⟩ := chosen_first _ _ choice ok
  have mem : choice.key ∈ (Credentials.keys url).map (· ++ ":") ++
      (if force then [""] else []) := by rw [shape]; simp
  rcases List.mem_append.mp mem with direct | loose
  · obtain ⟨key,used,h⟩ := List.mem_map.mp direct
    exact .inl ⟨key,used,h.symm⟩
  · right
    cases force <;> simp at loose ⊢
    exact loose

theorem credential_present (fields : List String) (force : Bool) (url : URL) (choice : Choice)
    (ok : select fields force url = some choice) :
    choice.scheme ≠ .anonymous ∨
      (choice.key ++ "certfile" ∈ fields ∧ choice.key ++ "keyfile" ∈ fields) := by
  obtain ⟨used,_,_,_,_,spec⟩ := chosen_first _ _ choice ok
  simp [Choice.present] at used
  rcases used with auth | tls
  · exact .inl (fun anonymous => by rw [anonymous] at auth; contradiction)
  · right
    apply (certificate_pair fields choice.key).mp
    exact (congrArg Choice.certificate spec).symm.trans tls

theorem confined (registry path : String) (scope target : URL)
    (h : destination registry path = .ok (scope,target)) :
    Submit.under scope target = true ∧ sameOrigin scope target = true := by
  simp only [destination] at h
  split at h
  · cases h
  split at h
  · split at h
    · rename_i safe
      cases h
      exact ⟨safe,(Bool.and_eq_true_iff.mp safe).1⟩
    · cases h
  · cases h

theorem endpoint_confined (registry path : String) (absolute : Bool) (scope target : URL)
    (h : endpoint registry path absolute = .ok (scope,target)) :
    Submit.under scope target = true ∧ sameOrigin scope target = true := by
  cases absolute
  · exact confined _ _ _ _ h
  simp only [endpoint,ite_true] at h
  split at h
  · cases h
  split at h
  · split at h
    · rename_i safe
      cases h
      exact ⟨safe,(Bool.and_eq_true_iff.mp safe).1⟩
    · cases h
  · cases h

theorem prepared_target (data : Json) (p : Prepared) (ok : prepare data = .ok p) :
    Submit.under p.base p.target = true ∧ sameOrigin p.base p.target = true := by
  simp only [prepare,bound_success] at ok
  obtain ⟨registry,_,⟨scope,dest⟩,placed,result⟩ := ok
  split at result
  · contradiction
  · cases result
    exact endpoint_confined registry _ _ scope dest placed

theorem offline_cache_only (earlier later cache : Bool) (method : String) :
    permit (policy true earlier later) method cache = true ↔
      cache = true ∧ (method = "GET" ∨ method = "HEAD") := by
  simp [permit,policy]

theorem offline_write (method : Submit.Method) (cache earlier later : Bool) :
    permit (policy true earlier later) method.text cache = false := by
  cases method <;> cases cache <;> rfl

theorem online_cache_priority (later : Bool) :
    (policy false true later).text = "force-cache" := by rfl

end Vnpm.Api.Transport
