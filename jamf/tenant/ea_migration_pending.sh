#!/bin/zsh

# Extension Attribute (String): "Pending" while temporary admin is still held.
[[ -f "/Library/Application Support/NewMigrationPrivilege/pending" ]] && r=Pending || r=None
echo "<result>$r</result>"