import Vnpm.Graph.Extension

namespace Vnpm.Runtime.Extension

open Graph.Extension Config

private def size? (path : String) : IO (Option Nat) := do
  match ← (System.FilePath.mk path).symlinkMetadata.toBaseIO with
  | .ok info => return some (if info.type == .file then info.byteSize.toNat else 1)
  | .error (.noFileOrDirectory ..) => return none
  | .error e => throw e

/-- Check extension selection on the filesystem path only. No JavaScript
    is evaluated, and a nonempty selected module is never silently ignored. -/
def check (root : String) (opts : Settings) : IO (Except Lockfile.Error Unit) := do
  let size ← match plan root opts with
    | .error e => return .error e
    | .ok .disabled => return .ok ()
    | .ok (.explicit path) =>
      let some size ← size? path | return .error (invalid opts.file "was not found")
      pure size
    | .ok .defaults =>
      let esm ← size? (Path.absolute root ".npm-extension.mjs")
      let cjs ← size? (Path.absolute root ".npm-extension.cjs")
      match choose root esm.isSome cjs.isSome with
      | .error e => return .error e
      | .ok none => return .ok ()
      | .ok (some _) => pure (esm.getD (cjs.getD 0))
  if size == 0 then
    return .error ⟨"ENPMEXTENSIONSHAPE", ".npm-extension must export a transformManifest function"⟩
  return .error ⟨"ENOTSUP", "vnpm cannot execute project extensions in this context"⟩

end Vnpm.Runtime.Extension
