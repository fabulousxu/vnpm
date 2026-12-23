import Vnpm.Api.ArbWorkspaceSet
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.ApiArbGather

namespace Vnpm.Api.ArbWorkspaceSet
open ArbDecision

theorem direct_edge (read : String → Bool) :
    follow read (rules.get "direct") =
      .bool (read "external" && read "target") := by
  change follow read (direct.encode id Json.bool) = _
  simp [direct,ArbNodeFlags.wire_any]

theorem ordinary_target (read : String → Bool) :
    follow read (rules.get "eligible") =
      .bool (read "target" && read "ordinary") := by
  change follow read (eligible.encode id Json.bool) = _
  simp [eligible,ArbNodeFlags.wire_any]

theorem incoming_origin (read : String → Bool) :
    follow read (rules.get "incoming") =
      .bool (read "root" || read "selected") := by
  change follow read (incoming.encode id Json.bool) = _
  simp [incoming,ArbNodeFlags.wire_any]

theorem no_workspace_target (read : String → Bool) (h : read "external" = false) :
    direct.trace read = ["external"] := by
  simp [direct,anyOf,alternatives,requireAll,Tree.trace,h]

theorem root_only (read : String → Bool) (h : read "root") :
    incoming.trace read = ["root"] := by
  simp [incoming,anyOf,alternatives,requireAll,Tree.trace,h]

theorem finish_shape {seen extras result : List Nat} (h : finish seen extras = some result) :
    seen = List.range' 1 seen.length ∧
      ∃ tail, ArbGather.wave seen.length extras = some tail ∧ result = seen ++ tail := by
  unfold finish at h
  obtain ⟨u,h₁,h₂⟩ := Option.bind_eq_some_iff.mp h
  obtain ⟨tail,w,e⟩ := Option.bind_eq_some_iff.mp h₂
  change some (seen ++ tail) = some result at e
  refine ⟨?_,tail,w,(Option.some.inj e).symm⟩
  by_cases ok : seen = List.range' 1 seen.length
  · exact ok
  · simp [guard,ok] at h₁

theorem seen_bounds {seen : List Nat} (ok : seen = List.range' 1 seen.length) (id : Nat) :
    id ∈ seen ↔ 0 < id ∧ id ≤ seen.length := by
  conv => lhs; rw [ok,List.mem_range']
  simp only [Nat.one_mul]
  constructor
  · rintro ⟨n,lo,eq⟩
    omega
  · intro h
    exact ⟨id-1,by omega,by omega⟩

theorem membership {seen extras result : List Nat} (h : finish seen extras = some result) (id : Nat) :
    id ∈ result ↔ id ∈ seen ∨ (seen.length < id ∧ id ∈ extras) := by
  obtain ⟨_,tail,w,rfl⟩ := finish_shape h
  rw [List.mem_append,ArbGather.wave_members _ _ _ w]

theorem preserve_prefix {seen extras result : List Nat} (h : finish seen extras = some result) :
    seen <+: result := by
  obtain ⟨_,tail,_,rfl⟩ := finish_shape h
  exact ⟨tail,rfl⟩

theorem no_duplicates {seen extras result : List Nat} (h : finish seen extras = some result) :
    result.Nodup := by
  obtain ⟨ok,tail,w,rfl⟩ := finish_shape h
  refine List.nodup_append.mpr ⟨?_,ArbGather.wave_nodup _ _ _ w,?_⟩
  · rw [ok]
    exact List.nodup_range'
  · intro id a x b eq
    subst x
    have ha := (seen_bounds ok id).mp a
    have hb := (ArbGather.wave_members _ _ _ w id).mp b
    omega

theorem reject_gap (seen extras : List Nat) (gap : seen ≠ List.range' 1 seen.length) :
    finish seen extras = none := by
  cases h : finish seen extras with
  | none => rfl
  | some result => exact False.elim (gap (finish_shape h).1)

end Vnpm.Api.ArbWorkspaceSet
