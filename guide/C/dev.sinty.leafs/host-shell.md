---
title: The Host Shell
description: Work outside the sandbox.
---

Leafs normally opens **ush**, a Linux environment where a mistake cannot damage your system. The **Host Shell** runs directly on Sinty OS instead. Its window is red, so you always know where you are.

> Anything you run in the host shell can read, change or delete whatever your account can reach.

The first time, type `yes` to continue, or `yes, always` to stop being asked.

The host shell is **fnsh**: commands are written as Foundation calls, for example `ls()` or `run("top", [])`. Type `help()` for a short guide inside the shell.
