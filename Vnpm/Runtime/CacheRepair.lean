import Vnpm.Runtime.Cache

namespace Vnpm.Runtime.CacheRepair

open Integrity System

/-- A direct tarball lookup may evict only a unique, unambiguous content
    address. Never infer an address from an HTTP error or its text. -/
def address (claim : String) : Option (Hash × List String) := do
  let [h] := parse claim | none
  let parts ← Cache.content h
  return (h, parts)

def evict (expected measured : Hash) (links : Nat) (regular canonical : Bool) :=
  regular && canonical && links == 1 && expected.alg == measured.alg &&
    !matchesDigest [expected] measured

/-- Re-read the blob and measure it again before removal. As with cache
    writes we assume stable directory entries during the last stat/unlink. -/
def discard (root : FilePath) (claim : String) : IO Unit := do
  let some (h, parts) := address claim | return
  let some path ← DiskCache.pathFor root parts | return
  let actual ← measure h.alg (← IO.FS.readBinFile path)
  let some current ← DiskCache.pathFor root parts | return
  let stat ← current.symlinkMetadata
  let canonical := current == path && (← IO.FS.realPath current) == path
  if evict h actual stat.numLinks.toNat (stat.type == .file) canonical then
    IO.FS.removeFile current
  else if !matchesDigest [h] actual then
    throw (IO.userError s!"Unsafe cache entry: {current}")

end Vnpm.Runtime.CacheRepair
