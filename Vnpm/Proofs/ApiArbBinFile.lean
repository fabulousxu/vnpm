import Vnpm.Api.ArbBinFile
import Vnpm.Proofs.BinLinks

namespace Vnpm.Api.ArbBinFile
open Install.BinLinks

theorem component (path part : String) (allow : permitted path) (present : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  simp only [permitted,Bool.and_eq_true] at allow
  exact safe_component _ _ allow.1 present

theorem blocked_metadata (path : String)
    (mem : path ∈ ["package.json","package-lock.json","npm-shrinkwrap.json","yarn.lock",
      ".npmrc","node_modules/.package-lock.json"]) :
    plan (.arr [.str "path",.str path]) = .error blocked := by
  simp [plan,permitted,mem]

theorem header_shape (text : String) (body : ByteArray) (input : headerBytes text = some body) :
    text.length ≤ 2048 ∧ (∀ c ∈ text.toList, c.toNat < 256) ∧
      body.data = (text.toList.map (fun c => c.toNat.toUInt8)).toArray := by
  unfold headerBytes at input
  cases h : (text.length ≤ 2048 && text.toList.all (fun c => c.toNat < 256)) <;>
    simp [guard,h] at input
  · cases input
  · subst body
    simp at h
    exact ⟨h.1,h.2,rfl⟩

theorem no_truncation (text : String) (body : ByteArray) (input : headerBytes text = some body) :
    body.size ≤ 2048 ∧ body.data.toList.map UInt8.toNat = text.toList.map Char.toNat := by
  obtain ⟨bound,all,shape⟩ := header_shape text body input
  constructor
  · simpa [ByteArray.size,shape,String.length_toList] using bound
  · rw [shape]
    simp only [List.map_map]
    exact List.map_congr_left fun c h => by
      simp [Nat.mod_eq_of_lt (all c h)]

theorem mode_bound (current mask : Nat) (head : ByteArray) :
    ∃ bits : Nat, bits < 512 ∧
      inspect current mask head = .arr [.num bits,.bool (windows head)] :=
  ⟨_,no_special_bits current mask,rfl⟩

theorem valid_update (body : ByteArray) (packet : Wire.Packet)
    (success : repairBody body = .ok packet) :
    windows body ∧ packet.body = repair body ∧ packet.metadata = .null := by
  cases h : windows body <;> simp [repairBody,h] at success
  subst packet
  exact ⟨rfl,rfl,rfl⟩

theorem recheck (body : ByteArray) :
    repairBody body = .error invalid ↔ windows body = false := by
  cases h : windows body <;> simp [repairBody,h]

theorem invalid_bits (current mask : Nat) (text : String) (h : current ≥ 512 ∨ mask ≥ 512) :
    plan (.arr [.num ⟨.ofNat current,0⟩,.num ⟨.ofNat mask,0⟩,.str text]) = .error invalid := by
  rw [plan]
  simp [h]
  rfl

end Vnpm.Api.ArbBinFile
