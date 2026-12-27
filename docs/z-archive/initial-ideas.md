# Initial ideas for fx-macroscope (MACS)


## First pass

Background:
- I have a DIY agentic coding harness called fx-microagent (MICA)
- It has a terminal interface or a text interface
- I am currently using Ghostty and multiple tabs to simultaneously operate multiple instances of MICA at one time. Multiple instances per microspace and multiple microspaces simultaneously.

Initial goal:
- I would like to create an early prototype of fx-macroscope (MACS)
- MACS would initially be a simplistic clone of Ghostty

The differences between MACS and Ghostty would initially be:
- MACS would have a navbar down the LHS of each window, instead of tabs across the top
- The navbar would contain more information about each MICA instance than is practical to fit into a Ghostty tab
- When starting a new terminal instance, MACS would require selecting ('opening') a directory containing a '.fx-microagent/' subdirectory.
- Minimal menu items and controls, focusing on essential functionality for managing MICA instances.

Ideas re technologies for implementation:
- Targetting MacOS only
- Built in Swift with SwiftUI
- Based heavily on libghosttty

Sources of inspiration and how-to:
- [ghostty](https://github.com/ghostty-org/ghostty)
- [cmux](https://github.com/manaflow-ai/cmux)
- [forge](https://github.com/rsml/forge)


## Revisions after discussion w/AI

- Start out based on [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) instead of libghosttty
