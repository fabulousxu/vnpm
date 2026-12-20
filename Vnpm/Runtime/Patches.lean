import Vnpm.Resolver.Patches
import Vnpm.Runtime.Digest

namespace Vnpm.Runtime.Patches

open Resolver.Patches

/-- Read the resolved regular file only after checking both paths. The
    returned bytes, not a second read, are used during materialization. -/
def reader (root : String) : Read IO := fun path absolute => do
  let .ok real ← (IO.FS.realPath absolute).toBaseIO | return .error (missing path)
  unless internal root real.toString do return .error (escapeError path)
  let .ok stat ← real.symlinkMetadata.toBaseIO | return .error (missing path)
  if stat.type != .file then return .error (missing path)
  if stat.byteSize.toNat > 64 * 1024 * 1024 then
    return .error ⟨"EFBIG", "Patch file exceeds 64 MiB: " ++ path⟩
  let .ok content ← (IO.FS.readBinFile real).toBaseIO | return .error (missing path)
  let integrity := (← measure .sha512 content).render
  return .ok ⟨path, integrity, content⟩

end Vnpm.Runtime.Patches
