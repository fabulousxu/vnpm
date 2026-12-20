import Vnpm.Lockfile.Load
import Vnpm.Proofs.Object

namespace Vnpm.Lockfile

theorem envelope_fields (raw version : Json) :
    (envelope raw version).get? "lockfileVersion" = some version ∧
    (envelope raw version).get? "requires" = some (.bool true) ∧
    (envelope raw version).get? "packages" = some (table (raw.get "packages")) ∧
    (envelope raw version).get? "dependencies" = some (table (raw.get "dependencies")) := by
  simp (disch := decide) [envelope, Json.get_set, Json.get_set_other]

theorem table_idempotent (d : Json) : table (table d) = table d := by
  unfold table
  split <;> simp_all [Package.Update.truthy]

theorem envelope_idempotent (raw version : Json) :
    envelope (envelope raw version) version = envelope raw version := by
  rcases envelope_fields raw version with ⟨ver, req, pkgs, deps⟩
  have shape : Json.obj (envelope raw version).fields = envelope raw version := rfl
  rw [envelope, Json.set_existing shape ver, Json.set_existing shape req]
  simp only [Json.get, pkgs, deps, Option.getD_some, table_idempotent]
  unfold Json.get at pkgs deps
  rw [Json.set_existing shape pkgs, Json.set_existing shape deps]

theorem envelope_other (raw version : Json) {key : String}
    (h : key ∉ ["lockfileVersion", "requires", "packages", "dependencies"]) :
    (envelope raw version).get? key = raw.get? key := by
  simp only [List.mem_cons, List.not_mem_nil, or_false, not_or] at h
  simp [envelope, Json.get_set_other, h.1, h.2.1, h.2.2.1, h.2.2.2]

theorem reject_future {input : Input} (opts : Options)
    (newer : unsupported (input.data.get "lockfileVersion")) :
    load opts input = .error (tooNew (input.data.get "lockfileVersion")) := by
  simp only [load, newer, ↓reduceIte]
  rfl

theorem hidden_version (input : Json) (opts : Options) (hidden : opts.hidden) :
    chooseVersion opts input = .num defaultVersion := by
  simp [chooseVersion, hidden]

theorem virtual_loaded (state : State) :
    requireVirtual state = .ok state ↔ state.loaded := by
  unfold requireVirtual
  split <;> simp_all

end Vnpm.Lockfile
