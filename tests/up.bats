#!/usr/bin/env bats

setup() {
  bin="$BATS_TEST_TMPDIR/bin"
  mkdir "$bin"
  # Isolate the script from real network tools, even if a mock is missing.
  for tool in ip nft sysctl modprobe umount rm jool jool_siit; do
    ln -s "$BATS_TEST_DIRNAME/mock-command" "$bin/$tool"
  done
  for tool in dirname cksum awk cat; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  trace="$BATS_TEST_TMPDIR/trace"
  config="$BATS_TEST_TMPDIR/jool.json"
  touch "$config"
  ns="jool-test-$$"
}

start() {
  : > "$trace"
  run env -i PATH="$bin" TRACE="$trace" JOOL_ENV_FILE=/dev/null \
    JOOL_MODE=nat64 JOOL_CONFIG="$config" NETNS_NAME="$ns" HOST_VETH=test0 \
    JOOL_NFT_TABLE=test_nat "$@" "${TEST_SHELL:-/bin/sh}" "$BATS_TEST_DIRNAME/../up.sh" test
  calls=$(cat "$trace")
}

@test "default startup loads Jool without changing host forwarding" {
  start
  [ "$status" -eq 0 ]
  [[ "$calls" == *"ip netns exec $ns jool file handle $config"* ]]
  [[ "$calls" != *$'\nsysctl '* ]]
  [[ "$calls" != *"delete "* ]]
}

@test "IPv4 and IPv6 forwarding can be set independently" {
  for v4 in 0 1; do
    for v6 in 0 1; do
      start HOST_IPV4_FORWARD="$v4" HOST_IPV6_FORWARD="$v6"
      [ "$status" -eq 0 ]
      [ "$(grep -Fxc 'sysctl -qw net.ipv4.ip_forward=1' "$trace")" -eq "$v4" ]
      [ "$(grep -Fxc 'sysctl -qw net.ipv6.conf.all.forwarding=1' "$trace")" -eq "$v6" ]
    done
  done
}

@test "invalid forwarding settings fail with the offending key" {
  for key in HOST_IPV4_FORWARD HOST_IPV6_FORWARD; do
    start "$key=invalid"
    [ "$status" -ne 0 ]
    [[ "$output" == *"$key must be a boolean"* ]]
    [[ "$calls" != *"ip netns add"* ]]
  done
}

@test "a failed forwarding write still aborts startup" {
  start HOST_IPV4_FORWARD=yes FAIL_AT="sysctl -qw net.ipv4.ip_forward"
  [ "$status" -eq 42 ]
  [[ "$calls" != *"ip netns add"* ]]
}

@test "invalid configuration never tears down a running instance" {
  start JOOL_CONFIG="$BATS_TEST_TMPDIR/missing.json" EXISTING_NS=1 EXISTING_LINK=1
  [ "$status" -ne 0 ]
  [ -z "$calls" ]
}

@test "a failed probe leaves an existing namespace reference intact" {
  # Redirect the reference check to a test file outside /var/run/netns.
  echo 'netns_ref_path() { echo "$TEST_REF"; }' > "$BATS_TEST_TMPDIR/test.env"
  touch "$BATS_TEST_TMPDIR/ref"
  start JOOL_ENV_FILE="$BATS_TEST_TMPDIR/test.env" TEST_REF="$BATS_TEST_TMPDIR/ref"
  [ "$status" -ne 0 ]
  [[ "$calls" != *"umount "* ]]
  [[ "$calls" != *"rm -f "* ]]
  [[ "$calls" != *"ip netns add"* ]]
}

@test "a duplicate start leaves the existing instance and host rules alone" {
  start EXISTING_NS=1 EXISTING_LINK=1 HOST_MASQUERADE=1 HOST_ROUTE6=64:ff9b::/96
  [ "$status" -ne 0 ]
  [[ "$output" == *"network namespace already exists"* ]]
  [ "$calls" = "ip netns exec $ns true" ]
}

@test "an existing host interface is never deleted" {
  start EXISTING_LINK=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"host veth already exists"* ]]
  [[ "$calls" != *"delete "* ]]
}

@test "failed namespace creation does not roll back anyone else's resources" {
  start FAIL_AT="ip netns add" HOST_MASQUERADE=1 HOST_ROUTE4=192.0.2.0/24
  [ "$status" -eq 42 ]
  [[ "$calls" != *"delete "* ]]
  [[ "$calls" != *"route del "* ]]
}

@test "failed veth creation rolls back only the new namespace" {
  start FAIL_AT="ip link add" HOST_MASQUERADE=1
  [ "$status" -eq 42 ]
  [[ "$calls" == *"ip netns delete $ns"* ]]
  [[ "$calls" != *"ip link delete"* ]]
  [[ "$calls" != *"nft "* ]]
}

@test "failed Jool setup removes the new veth and namespace" {
  start FAIL_AT="ip netns exec $ns jool file handle" HOST_MASQUERADE=1
  [ "$status" -eq 42 ]
  [[ "$calls" == *"ip link delete dev test0"* ]]
  [[ "$calls" == *"ip netns delete $ns"* ]]
  [[ "$calls" != *"nft "* ]]
}

@test "a conflicting NAT table is never deleted" {
  start HOST_MASQUERADE=1 FAIL_AT="nft -f -"
  [ "$status" -eq 42 ]
  [[ "$calls" == *"create table ip test_nat"* ]]
  [[ "$calls" != *"nft delete"* ]]
  [[ "$calls" == *"ip netns delete $ns"* ]]
}

@test "a host route conflict rolls back the new NAT table and veth" {
  start HOST_MASQUERADE=1 HOST_ROUTE4=192.0.2.0/24 FAIL_AT="ip route add"
  [ "$status" -eq 42 ]
  [[ "$calls" == *"nft delete table ip test_nat"* ]]
  [[ "$calls" == *"ip link delete dev test0"* ]]
  [[ "$calls" != *"route del 192.0.2.0/24"* ]]
}
