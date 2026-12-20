import Vnpm.Runtime.Sigstore

namespace Vnpm.Runtime.Sigstore

open Registry.Provenance

theorem invalid_reply {data : ByteArray} (bad : String.fromUTF8? data = none) :
    result data = .error unavailable := by
  simp [result,bad]
  rfl

theorem rejected {data : ByteArray} {text : String} {reply : Json}
    (shape : String.fromUTF8? data = some text) (parsed : Json.parse text = .ok reply)
    (no : (reply.get "ok" == .bool true) = false) :
    ∀ doc, result data ≠ .ok doc := by
  intro doc ok
  simp only [result,shape,parsed,no] at ok
  simp at ok
  split at ok <;> contradiction

theorem request (payload token : String) :
    (signingInput payload token).get? "payload" = some (.str payload) ∧
    (signingInput payload token).get? "type" = some (.str payloadType) ∧
    (signingInput payload token).get? "token" = some (.str token) := by
  exact ⟨rfl,rfl,rfl⟩

theorem exact_statement {message : String} {reply bundle : Json}
    (ok : signed message reply = .ok bundle) :
    bundle = reply.get "bundle" ∧ (bundle.get "dsseEnvelope").text "payloadType" = payloadType ∧
      (bundle.get "dsseEnvelope").text "payload" = Binary.base64 message.toUTF8 := by
  simp only [signed] at ok
  split at ok
  · rename_i proof
    cases ok
    exact ⟨rfl,by simpa using proof⟩
  · contradiction

end Vnpm.Runtime.Sigstore
