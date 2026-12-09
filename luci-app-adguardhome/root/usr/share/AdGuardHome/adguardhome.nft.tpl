chain adg_prerouting {
    type nat hook prerouting priority dstnat; policy accept;

__WAN_SKIP_RULE__
    fib daddr type local udp dport 53 redirect to :__AGH_PORT__
    fib daddr type local tcp dport 53 redirect to :__AGH_PORT__
}

chain adg_output {
    type nat hook output priority dstnat; policy accept;

    ip daddr 127.0.0.0/8 udp dport 53 redirect to :__AGH_PORT__
    ip daddr 127.0.0.0/8 tcp dport 53 redirect to :__AGH_PORT__
    ip6 daddr ::1 udp dport 53 redirect to :__AGH_PORT__
    ip6 daddr ::1 tcp dport 53 redirect to :__AGH_PORT__
}
