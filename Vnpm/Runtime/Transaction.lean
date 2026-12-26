import Vnpm.Install.Replacement
import Vnpm.Lockfile.Load
import Vnpm.Runtime.Stamp
import Vnpm.Runtime.Pack

namespace Vnpm.Runtime.Transaction

open Install.Transaction System

def kind (path : FilePath) : IO (Option IO.FS.FileType) := do
  match ← path.symlinkMetadata.toBaseIO with
  | .ok stat => return some stat.type
  | .error (.noFileOrDirectory ..) => return none
  | .error e => throw e

def requireRoot (root : FilePath) : IO Unit := do
  unless root.isAbsolute && root.toString != "/" && (← IO.FS.realPath root) == root &&
      (← kind root) == some .dir do throw (IO.userError s!"Unsafe install root: {root}")

def parts (rel : String) : IO (List String) := do
  let path := rel.splitOn "/"
  unless Vnpm.Archive.safePath path do throw (IO.userError s!"Unsafe project path: {rel}")
  return path

/-- Missing parents allow a read to report absence. Links and non-directories
    are rejected even when their apparent destination is inside the project. -/
def parents (root : FilePath) (rel : String) : IO Bool := do
  let mut p := root
  for name in (← parts rel).dropLast do
    p := p / name
    match ← kind p with
    | none => return false
    | some .dir => pure ()
    | _ => throw (IO.userError s!"Unsafe project directory: {p}")
  return true

def read? (root : FilePath) (rel : String) : IO (Option String) := do
  if !(← parents root rel) then return none
  let file := root / rel
  match ← kind file with
  | some .file => return some (← IO.FS.readFile file)
  | none => return none
  | _ => throw (IO.userError s!"Expected regular project file: {file}")

structure Write where
  rel : String
  expected : Option String
  content : String
  deriving Repr

/-- A hidden lock attests to the state of the directories at publication.
    Its timestamp must be refreshed even when the bytes are unchanged. -/
def Write.refresh (w : Write) : Bool :=
  w.rel == Lockfile.Options.filename {hidden := true}

def Write.needsWrite (w : Write) : Bool :=
  w.refresh || w.expected != some w.content

theorem Write.needsWrite_iff (w : Write) :
    w.needsWrite = true ↔
      w.rel = "node_modules/.package-lock.json" ∨ w.expected ≠ some w.content := by
  simp [needsWrite, refresh, Lockfile.Options.filename]

def Write.check (w : Write) (root : FilePath) : IO Unit := do
  unless (← read? root w.rel) == w.expected do
    throw (IO.userError s!"File changed since it was read: {root / w.rel}")

structure Session where
  root : FilePath
  staging : String
  journal : IO.Ref (Array Action)
  before : Action → IO Unit
  labels : Std.HashMap String String := {}

def Session.fresh (s : Session) : IO String := do return s.staging ++ "/" ++ (← uuid)

/-- Keep the private random name as the sole authority for backups.
    A diagnostic retirement label can add exactly one bounded suffix. -/
def backupName (nonce : String) (label : Option String) : String :=
  match label with
  | none => nonce
  | some hint =>
    if hint.contains '/' || hint.contains '\x00' || nonce.utf8ByteSize + 1 + hint.utf8ByteSize > 255 then nonce
    else nonce ++ "-" ++ hint

def Session.backup (s : Session) (rel : String) : IO String := do
  return s.staging ++ "/" ++ backupName (← uuid) s.labels[rel]?

def observe (path : FilePath) : IO (Slot IO.FS.FileType) := do
  match ← kind path with
  | none => return .empty
  | some .dir => return .directory
  | some t => return .item t

/-- Guard each action with the same endpoint transition used by the proof.
    Under single-writer semantics rename cannot overwrite a new occupant.
    The operating system additionally rejects removal of nonempty parents. -/
def perform (root : FilePath) (a : Action) : IO Unit := do
  let mut endpoints := #[]
  for rel in a.paths do
    unless ← parents root rel do throw (IO.userError s!"Missing parent: {rel}")
    endpoints := endpoints.push (rel, ← observe (root / rel))
  unless permit a endpoints.toList do throw (IO.userError s!"Install target changed: {repr a}")
  match a with
  | .mkdir rel => IO.FS.createDir (root / rel)
  | .rmdir rel => IO.FS.removeDir (root / rel)
  | .move src dst => IO.FS.rename (root / src) (root / dst)

def Session.apply (s : Session) (a : Action) : IO Unit := do
  s.before a
  perform s.root a
  s.journal.modify (record · a)

def Session.ensure (s : Session) (rel : String) : IO Unit := do
  let mut path := ""
  for name in ← parts rel do
    path := if path.isEmpty then name else path ++ "/" ++ name
    match ← kind (s.root / path) with
    | some .dir => pure ()
    | none => s.apply (.mkdir path)
    | _ => throw (IO.userError s!"Unsafe install directory: {s.root / path}")

/-- Allocate a backup after observing the destination. Every move, even a
    solitary removal, follows the same pure replacement plan. -/
def Session.replace (s : Session) (p : Pending) : IO Replacement := do
  let rel := p.dest
  if let some staged := p.source then
    unless staged.startsWith (s.staging ++ "/") do throw (IO.userError "Invalid staging location")
    let dir := String.intercalate "/" (← parts rel).dropLast
    if !dir.isEmpty then s.ensure dir
  let mut backup := none
  if ← parents s.root rel then
    if (← kind (s.root / rel)).isSome then backup := some (← s.backup rel)
  let job := p.reserve backup
  for action in job.actions do s.apply action
  return job

/-- Retire the last path component, including a symlink itself. -/
def Session.retire (s : Session) (rel : String) : IO Unit :=
  discard <| s.replace ⟨rel,none⟩

def Session.publish (s : Session) (staged rel : String) : IO Unit :=
  discard <| s.replace ⟨rel,some staged⟩

def Session.write (s : Session) (writes : List Write) : IO Unit := do
  let mut staged := #[]
  for w in writes do
    w.check s.root
    if !w.needsWrite then continue
    let name ← s.fresh
    let dest := s.root / name
    let handle ← IO.FS.Handle.mk dest .writeNew
    handle.putStr w.content
    handle.flush
    if w.expected.isSome then
      let some mode := (← Pack.modes s.root [w.rel])[0]? | throw (IO.userError "Missing file mode")
      IO.Prim.setAccessRights dest (mode % 512).toUInt32
    staged := staged.push (w, name, if w.refresh then some handle else none)
  for (w, name, refresh) in staged do
    w.check s.root
    s.publish name w.rel
    -- The rename updates the parent directory after staging the file. On
    -- Linux ftruncate at the flushed EOF updates mtime without changing
    -- bytes, reopening the path, or touching the old inode on rollback.
    if let some handle := refresh then handle.truncate

/-- The inverse of a creation is removal. The inverse of replacement
    checks the exact post-write content before restoring the old file. -/
def Write.inverse? (w : Write) : Option Write :=
  w.expected.map fun old => ⟨w.rel,some w.content,old⟩

def Session.restoreFiles (s : Session) (writes : List Write) : IO Unit := do
  for w in writes do
    unless (← read? s.root w.rel) == some w.content do
      throw (IO.userError s!"Refusing to restore over a changed file: {s.root / w.rel}")
  for w in writes do
    if w.expected.isNone then s.retire w.rel
  s.write (writes.filterMap (·.inverse?))

/-- The inverse log may interleave removal of new files with restoration
    of old files. Classify completed actions without reordering the log. -/
structure Elapsed where
  cleanup : Nat := 0
  restore : Nat := 0
  deriving BEq

def restoring (staging : String) : Action → Bool
  | .move src _ => src.startsWith (staging ++ "/")
  | _ => false

def Elapsed.add (t : Elapsed) (staging : String) (a : Action) (ns : Nat) : Elapsed :=
  if restoring staging a then {t with restore := t.restore + ns}
  else {t with cleanup := t.cleanup + ns}

/-- No logging callback can preempt recovery. Notify only once all
    journaled actions and the private staging cleanup have succeeded. -/
def Session.rollback (s : Session) : IO Elapsed := do
  let mut dt := ({} : Elapsed)
  let mut start ← IO.monoNanosNow
  for a in recover (← s.journal.get) do
    perform s.root a
    let endTime ← IO.monoNanosNow
    dt := dt.add s.staging a (endTime - start)
    start := endTime
  IO.FS.removeDirAll (s.root / s.staging)
  return {dt with cleanup := dt.cleanup + ((← IO.monoNanosNow) - start)}

/-- Rename and backup within one filesystem. This does not offer crash
    recovery or isolation from concurrent directory substitutions. If a
    rollback fails, preserve all remaining backups for manual recovery. -/
def withSessionObserved (root : FilePath) (f : Session → IO α)
    (failed : α → String → BaseIO Unit)
    (before : Action → IO Unit := fun _ => pure ()) (reject : α → Bool := fun _ => false)
    (recovered : Nat → Nat → IO Unit := fun _ _ => pure ()) : IO α := do
  requireRoot root
  let name := ".vnpm-" ++ (← uuid)
  let dir := root / name
  let s : Session := {root, staging := name, journal := ← IO.mkRef #[], before}
  IO.FS.createDir dir
  let value ← try
    IO.setAccessRights dir {user := {read := true, write := true, execution := true}}
    f s
  catch cause =>
    let dt ← try s.rollback
      catch recovery =>
        throw (IO.userError s!"{cause}\nRollback failed: {recovery}\nBackups retained in {dir}")
    recovered dt.cleanup dt.restore
    throw cause
  -- A structured command failure carries streams and status that must
  -- survive rollback intact. Do not catch a failed rollback a second time.
  if reject value then
    let dt ← try s.rollback
      catch recovery =>
        -- Preserve the rejected value for observers that need the cause.
        -- This notification cannot throw or turn a failed rollback into success.
        let report := s!"Rollback failed: {recovery}\nBackups retained in {dir}"
        failed value report
        throw (IO.userError report)
    recovered dt.cleanup dt.restore
    return value
  try IO.FS.removeDirAll dir
  catch err => throw (IO.userError s!"Install committed, cleanup failed in {dir}: {err}")
  return value

def withSession (root : FilePath) (f : Session → IO α)
    (before : Action → IO Unit := fun _ => pure ()) (reject : α → Bool := fun _ => false)
    (recovered : Nat → Nat → IO Unit := fun _ _ => pure ()) : IO α :=
  withSessionObserved root f (fun _ _ => pure ()) before reject recovered

end Vnpm.Runtime.Transaction
