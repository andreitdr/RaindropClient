#!/bin/sh
# Builds ../RaindropServer for the tests that need a real server, into target/test-server. Those tests skip themselves
# without it. Run it again after the server changes. Needs the .NET SDK; leaves nothing in RaindropServer's folder.
set -eu
cd "$(dirname "$0")/.."

dotnet publish ../RaindropServer/ServerCli/ServerCli.csproj --configuration Release --self-contained --use-current-runtime \
  --artifacts-path "$PWD/target/test-server-build" --output "$PWD/target/test-server" --nologo --verbosity quiet
echo "Built target/test-server."
