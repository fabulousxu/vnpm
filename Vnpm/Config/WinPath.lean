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

/-- Native Windows keeps an optional current directory per drive.
    A drive with no matching current directory starts at its root. -/
def fallback (cwd : String) (env : Drives) (device : String) : Input :=
  let key := "=" ++ device.toLower
  let dir := if device.isEmpty then cwd else
    ((env.find? (fun p => p.1.toLower == key)).map Prod.snd).getD cwd
  let base := parse (if dir.isEmpty then cwd else dir)
  if device.isEmpty || base.device.isEmpty || base.device.toLower == device.toLower then base
  else {device, rooted := true}

structure Directory where
  device : String
  parts : List String
  deriving Repr, BEq

def Directory.render (d : Directory) : String :=
  d.device ++ "\\" ++ String.intercalate "\\" d.parts

def directory (cwd : String) (env : Drives) (args : List String) : Directory :=
  let suffix := gather args
  let full := if suffix.rooted && !suffix.device.isEmpty then suffix
    else suffix.prepend (fallback cwd env suffix.device)
  ⟨full.device,(full.parts.foldl Path.push []).reverse⟩

def resolve (cwd : String) (env : Drives) (args : List String) : String :=
  (directory cwd env args).render

def absolute (base path : String) : String := resolve base [] [path]

/-- dirname treats the first two components of an absolute UNC
    spelling as the root, including device namespaces. The input is an
    already resolved directory so no further dot reduction is needed. -/
def ancestors (path : String) : List String := Id.run do
  let s := path.replace "/" "\\"
  let raw := parse s
  let mut root := (Directory.mk raw.device []).render
  let mut parts := raw.parts
  if let "" :: "" :: server :: shares := s.splitOn "\\" then
    let share :: tail := shares.dropWhile (·.isEmpty) | return [s,"\\"]
    if tail.isEmpty then return [s]
    root := "\\\\" ++ server ++ "\\" ++ share ++ "\\"
    parts := tail
  return (parts.filter (!·.isEmpty)).foldl (fun dirs name =>
    let prior := dirs.headD root
    (if prior == root then root ++ name else prior ++ "\\" ++ name) :: dirs) [root]

def parent (path : String) : String :=
  let dirs := ancestors path
  dirs[1]?.getD (dirs.headD path)

def resolveField (cwd home : String) (env : Drives) (value : String) : String :=
  if !home.isEmpty && (value.startsWith "~/" || value.startsWith "~\\") then
    resolve cwd env [home,(value.drop 2).toString]
  else resolve cwd env [value]

end Vnpm.Config.WinPath
