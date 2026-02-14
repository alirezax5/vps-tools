"# vps"

download:
```
wget https://raw.githubusercontent.com/alirezax5/vps-tools/refs/heads/main/file.sh

chmod +x file.sh
```

run :
```
./file.sh
```

or direct :

```
./file.sh sit add <tunnel_name> <remote_ip> <local_ip> <ipv6_address> [mtu]
./file.sh sit edit <tunnel_name> <remote_ip> <local_ip> <ipv6_address> [mtu]
./file.sh sit delete <tunnel_name>

./file.sh gre add <tunnel_name> <remote_ip> <local_ip> <ipv4_range>
./file.sh gre edit <tunnel_name> <remote_ip> <local_ip> <ipv4_range>
./file.sh gre delete <tunnel_name>
```