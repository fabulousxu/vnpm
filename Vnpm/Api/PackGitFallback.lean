import Vnpm.Api.PackGitNetwork

namespace Vnpm.Api.PackGitFallback

open Package PackGit PackGitNetwork

/-- Reconstruct the trusted target from the original spec. Neither an
    error body nor a redirect can supply a replacement repository URL. -/
def repository (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) : Except Api.Error Job := do
  PackStore.location cache
  let u ← select s offline
  if s.pinned.isSome && PackGitStore.pinned s.git && u.transport == .https &&
      (ca.isEmpty || (Pack.absolute ca && Registry.Http.safeValue ca)) then
    return ⟨s,u,cache,rules,opts,ca,mode⟩
  throw unsupported

def recover : Json → Except Api.Error Transfer
  | .arr [.arr [data,.str cache,.str rules,.obj opts,.bool offline,.str ca,mode],value,.bool seen] => do
    let job ← repository (← read data) offline ca cache rules (← PackPick.settings (.obj opts)) (← hint mode)
    transfer job value seen
  | _ => .error invalid

def http (status : Nat) (input : Json) : Except Api.Error Transfer :=
  if 400 ≤ status && status < 600 then recover input else .error invalid

def dispatch : Json → Except Api.Error Transfer
  | .arr [raw,.str status] => do
    let some n := status.toNat? | throw invalid
    http n raw
  | _ => .error invalid

/-- Accept an unrecognized response only if the parser rejected the
    very first header. Never turn extraction failures, gzip errors or
    valid entries followed by damage into a different transport. -/
def unrecognized (bytes : ByteArray) : Bool :=
  let head := bytes.extract 0 Vnpm.Archive.Tar.block
  !bytes.isEmpty && !(bytes[0]? == some 31 && bytes[1]? == some 139) &&
    head.data.any (· != 0) && (Vnpm.Archive.Tar.header head).isNone

def archiveError (bytes : ByteArray) (message : String) : Api.Error :=
  let retry := message == "invalid tar header" && unrecognized bytes
  {code := "TAR_BAD_ARCHIVE",message,details := if retry then [("retryGit",.bool true)] else []}

def fallback (input : Json) (bytes : ByteArray) : Except Api.Error Transfer :=
  match input with
  | .arr [raw,.null] =>
    if bytes.size ≤ Vnpm.Archive.Tar.block && unrecognized bytes then recover raw else .error invalid
  | _ => if bytes.isEmpty then dispatch input else .error invalid

def mismatch : Api.Error :=
  {code := "EGITCHECKOUT",message := "Downloaded Git commit does not match the requested revision"}

def verify (s : Source) (id : GitSource.Id) : Except Api.Error Unit :=
  if s.git.attrs.commit == some id.text then .ok () else .error mismatch

def finish (refs : List GitSource.Ref) (id : GitSource.Id) (packet : Wire.Packet) : Wire.Packet :=
  let mode := GitRemote.discovery refs id.text false
  {packet with metadata := .arr [packet.metadata,selection mode]}

end Vnpm.Api.PackGitFallback
