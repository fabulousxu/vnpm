import Vnpm.Config.PathParts

namespace Vnpm.Config.WinPath

/-- The device is a drive, a UNC server and share, or empty for a
    rooted path whose drive depends on earlier arguments. -/
structure Input where
  device : String := ""
  rooted : Bool := false
  parts : List String := []
  deriving Inhabited, Repr, BEq

def forward (c : Char) : Char := if c == '\\' then '/' else c

def sections (s : String) : List String := (s.split '/').toList.map String.Slice.copy

def parse (raw : String) : Input := Id.run do
  let s := raw.map forward
  let pieces := sections s
  if s.startsWith '/' then
    if let "" :: "" :: server :: rest := pieces then
      if !server.isEmpty then
        if let share :: tail := rest.dropWhile (·.isEmpty) then
          if server == "?" || server == "." then return ⟨"\\\\" ++ server,true,share :: tail⟩
          return ⟨"\\\\" ++ server ++ "\\" ++ share,true,tail⟩
    return ⟨"",true,pieces.tail⟩
  if let drive :: ':' :: tail := s.toList then
    if drive.isAlpha then
      let body := String.ofList tail
      return ⟨String.ofList [drive,':'],body.startsWith '/',sections body⟩
  return ⟨"",false,pieces⟩

/-- Read arguments right to left. A rooted suffix still inherits a
    device, while a drive-relative suffix can only inherit a directory
    from that same drive. -/
def Input.prepend (suffix prior : Input) : Input :=
  if !suffix.device.isEmpty && !prior.device.isEmpty &&
      prior.device.toLower != suffix.device.toLower then suffix
  else
    let device := if suffix.device.isEmpty then prior.device else suffix.device
    if suffix.rooted then {suffix with device}
    else ⟨device,prior.rooted,prior.parts ++ suffix.parts⟩

def gather (args : List String) : Input :=
  args.foldr (fun s suffix => if s.isEmpty then suffix else suffix.prepend (parse s)) {}

abbrev Drives := List (String × String)

/-- A native Windows process can have a current directory per drive.
    Empty drive entries fall back to the process working directory. -/
def drivePath (cwd : String) (env : Drives) (device : String) : String :=
  let key := "=" ++ device.toLower
  let dir := if device.isEmpty then cwd else
    ((env.find? (fun p => p.1.toLower == key)).map Prod.snd).getD cwd
  if dir.isEmpty then cwd else dir

/-- The absolute directory used for ordinary drive letters. -/
def fallback (cwd : String) (env : Drives) (device : String) : Input :=
  let base := parse (drivePath cwd env device)
  if device.isEmpty || base.device.isEmpty || base.device.toLower == device.toLower then base
  else {device, rooted := true}

structure Directory where
  device : String
  parts : List String
  deriving Repr, BEq

def Directory.render (d : Directory) : String :=
  d.device ++ "\\" ++ String.intercalate "\\" d.parts

def absoluteDirectory (cwd : String) (env : Drives) (suffix : Input) : Directory :=
  let full := if suffix.rooted && !suffix.device.isEmpty then suffix
    else suffix.prepend (fallback cwd env suffix.device)
  ⟨full.device,(full.parts.foldl Path.push []).reverse⟩

def directory (cwd : String) (env : Drives) (args : List String) : Directory :=
  absoluteDirectory cwd env (gather args)

/-- Node uses the working directory verbatim on these inputs, including
    a UNC root that did not end in a separator. -/
def currentOnly (cwd : String) : List String → Bool
  | [] => true
  | [item] => (item.isEmpty || item == ".") && (cwd.startsWith '/' || cwd.startsWith '\\')
  | _ => false

/-- With no matching drive directory, Node converts an ordinary X:\ cwd
    to the requested drive root. A foreign UNC cwd is instead ignored,
    leaving a drive-relative suffix and any unresolved '..' components. -/
def remainsRelative (cwd : String) (env : Drives) (suffix : Input) : Bool :=
  !suffix.rooted && !suffix.device.isEmpty &&
    let path := drivePath cwd env suffix.device
    let device := (parse path).device
    !device.isEmpty && device.toLower != suffix.device.toLower && path.toList[2]? != some '\\'

def relativeParts (suffix : Input) : List String :=
  (suffix.parts.foldl (Path.stagePush false) []).reverse

def resolve (cwd : String) (env : Drives) (args : List String) : String :=
  let suffix := gather args
  if suffix.device.isEmpty && currentOnly cwd args then cwd.replace "/" "\\"
  else if remainsRelative cwd env suffix then
    suffix.device ++ String.intercalate "\\" (relativeParts suffix)
  else (absoluteDirectory cwd env suffix).render

def absolute (base path : String) : String := resolve base [] [path]

def separator (c : Char) : Bool := c == '/' || c == '\\'

/-- Width of the literal dirname root, measured in characters. A UNC
    server and share include one trailing separator if present. Unlike
    resolve, dirname treats a namespace name as the server component. -/
def rootWidth (chars : List Char) : Nat := Id.run do
  let c :: tail := chars | return 0
  if separator c then
    let second :: server :: rest := tail | return 1
    if !separator second || separator server then return 1
    let share := (rest.dropWhile (!separator ·)).dropWhile separator
    if share.isEmpty then return 1
    let suffix := share.dropWhile (!separator ·)
    return chars.length - suffix.tail.length
  if c.isAlpha then
    if let ':' :: more := tail then
      return if more.head?.any separator then 3 else 2
  return 0

/-- Skip trailing separators and the last component. Preserve the
    remaining spelling, including repeated separators and dot components. -/
def parentWidth (chars : List Char) : Nat :=
  let root := rootWidth chars
  let rest := ((chars.drop root).reverse.dropWhile separator).dropWhile (!separator ·)
  root + rest.tail.length

def parent (path : String) : String :=
  let size := parentWidth path.toList
  if size == 0 then "." else String.ofList (path.toList.take size)

def distance (path : String) : Nat :=
  if path == "." then 0 else path.length + 1

theorem parent_decreases (path : String) (step : parent path ≠ path) :
    distance (parent path) < distance path := by
  have ne : path ≠ "." := by
    rintro rfl
    exact step (by decide)
  simp only [distance,beq_iff_eq,ne,ite_false]
  split
  · omega
  · rename_i diff
    by_cases h : parentWidth path.toList = 0
    · exact (diff (by simp [parent,h])).elim
    · simp only [parent,beq_iff_eq,h,ite_false] at step ⊢
      have short : parentWidth path.toList < path.toList.length := by
        apply Nat.lt_of_not_le
        intro wide
        exact step (by rw [List.take_of_length_le wide, String.ofList_toList])
      rw [String.length_ofList,List.length_take, Nat.min_eq_left (Nat.le_of_lt short)]
      rw [String.length_toList] at short
      omega

def ancestors (path : String) : List String :=
  if _h : parent path = path then [path]
  else path :: ancestors (parent path)
termination_by distance path
decreasing_by exact parent_decreases path _h

def resolveField (cwd home : String) (env : Drives) (value : String) : String :=
  if !home.isEmpty && (value.startsWith "~/" || value.startsWith "~\\") then
    resolve cwd env [home,(value.drop 2).toString]
  else resolve cwd env [value]

end Vnpm.Config.WinPath
