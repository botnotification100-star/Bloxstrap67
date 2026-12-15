#!/bin/bash
set -e
clang -dynamiclib -fobjc-arc -O2 \
  -arch arm64 -arch x86_64 \
  -framework Cocoa -framework QuartzCore \
  -install_name @rpath/RbxMenu.dylib \
  -o RbxMenu.dylib RbxMenu.m
codesign -f -s - RbxMenu.dylib
echo "OK -> RbxMenu.dylib"
