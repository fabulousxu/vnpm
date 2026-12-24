namespace Vnpm.Config.Path

/-- Normalize one component of a rooted path, with the nearest
    component at the head. The drive or share root is not on this stack. -/
def push (stack : List String) (part : String) : List String :=
  if part == "" || part == "." then stack
  else if part == ".." then stack.tail
  else part :: stack

/-- A drive-relative resolution or staging path can retain leading parent
    components. A rooted path cannot go above its root. -/
def stagePush (rooted : Bool) (stack : List String) (part : String) : List String :=
  if !rooted && part == ".." && (stack.isEmpty || stack.head? == some "..") then ".." :: stack
  else push stack part

end Vnpm.Config.Path
