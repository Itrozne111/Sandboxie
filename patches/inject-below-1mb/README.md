# Injected code below the first megabyte, for single programs

SbieSvc places its code and, until the program starts, a data block in every boxed process, at random addresses in the
lowest 16 MB. A program that maps another machine's memory at that machine's own addresses, such as a recompiled Switch
game, needs the range from 1 MB up for itself and stops at once when a block lies there. One always does.

`InjectBelow1MB=Program.exe` in a box's section makes SbieSvc use free places below 1 MB, at most 15, for that program.
Without a free one it goes on as for every other program.

Security:

- Off by default. Only exact program names count: no wildcard, group, negation or bare `y`. A line in `[GlobalSettings]`
  holds for that name in every box. Programs outside the box that Sandboxie injects as well are left out.
- For every other process addresses, sizes, protections, order and error paths are the same as before.
- The blocks are no boundary: the driver enforces the sandbox and trusts no address of them. A program could always find
  and attack them inside its own process. An occupied place is refused by the kernel, so nobody can prepare one.
- What a named program loses is randomness: at most 15 places instead of up to 255. The code block holds ntdll addresses
  and unhooked system call stubs, so a guessed address helps an attack on a memory flaw of that program itself. Do not name
  browsers, online games or other programs that take in untrusted data.

Check after a build: the block of a named program lies below 0x100000, that of any other one anywhere below 0x1000000.
