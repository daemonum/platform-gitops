# Public Foundry gateway

Prepared hostname: `foundry.daemonum.net`.
Proposed dedicated MetalLB address: `10.13.40.251`.
Existing private gateway remains at `10.13.40.250`.

This change creates an additional GatewayClass, EnvoyProxy, Gateway, certificate,
and client policy using the existing Envoy Gateway controller. Its only listener
is HTTPS/TCP 443 for the exact Foundry hostname. Only HTTPRoutes from
`foundry-system` can attach. Existing MCP and relay routes still reference
`envoy-local`; this does not publish them. Namespace admission is not per-service
authorization: review future routes in foundry-system before attaching them.

The private client policy now targets envoy-local explicitly, preserving its
settings without giving the public gateway internal forwarded-header trust or
HTTP/3. The existing backend policy continues to apply to both gateways.

There is no Foundry server or HTTPRoute in this checkpoint. A working empty
gateway should return an unmatched-route response (normally 404), not a game.
Public DNS and the router are not changed by these manifests. No external-dns
target annotation is set: the private MetalLB address must not become public DNS.

## Validation completed

- Both Envoy and MetalLB Kustomize directories rendered successfully.
- Cluster API server-side dry-run accepted all rendered objects using Flux's
  field-manager name. Nothing was persisted. An initial run with a separate
  validation manager encountered ownership conflicts on existing Flux objects;
  no force or actual apply was used.
- Live read-only checks confirmed envoy-local is Programmed at 10.13.40.250,
  the existing local certificate is Ready, and no LoadBalancer service currently
  reports 10.13.40.251. This does not prove that address is unused outside Kubernetes.

Not yet verified: LAN address reservation, new certificate issuance, generated
public proxy readiness, TLS handshake, WAN reachability, or Foundry WebSockets.

## Deployment and testing

1. Reserve/check 10.13.40.251 outside DHCP and other LAN devices before rollout.
2. Deliver through the normal user commit/push and Flux workflow. Do not apply
   these resources manually. The existing MetalLB prerequisite controls ordering.
3. Check readiness:

   ```sh
   kubectl -n network-system get gateway envoy-public
   kubectl -n network-system get certificate foundry-public
   kubectl -n network-system get services
   kubectl -n network-system get clienttrafficpolicy public-client-policy -o yaml
   ```

   Require Gateway Accepted/Programmed and resolved certificate references,
   Certificate Ready, and the dedicated TCP 443 LoadBalancer address.
4. From the LAN, test DNS/SNI and certificate verification without changing DNS:

   ```sh
   curl -v --resolve foundry.daemonum.net:443:10.13.40.251 https://foundry.daemonum.net/
   ```

   Expect a valid certificate and an unmatched-route response. Do not use `-k`.
   Check that an existing private hostname directed to this IP does not serve
   its private application. Verify normal private access still works at .250.
5. For the external test, set the public DNS A record to the actual WAN IPv4
   (DNS-only if using Cloudflare DNS). Do not publish .251 or an unconfigured AAAA.
   On the UDM Pro forward WAN **TCP 443 -> 10.13.40.251 TCP 443**. Do not forward
   to .250, expose port 30000, enable DMZ, or forward UDP for this configuration.
6. From cellular data with Wi-Fi disabled, visit https://foundry.daemonum.net/.
   Verify the same TLS and unmatched-route response. Failure is a reason to
   inspect DNS, WAN/double NAT, firewall, and gateway logs, not to open more ports.
7. Once Foundry is deployed separately, attach only its HTTPRoute to envoy-public
   and test login, uploads, and sustained WebSocket gameplay through HTTPS.

Certificates use the existing Cloudflare DNS-01 issuer. That challenge uses DNS
records and does not require inbound port 80. DNS alone does not forward traffic.

## Rollback

Remove/disable the UDM TCP 443 forwarding rule first to stop public access.
Remove the new public DNS record if it was created. Then revert this gateway
checkpoint through Git and let Flux prune the public resources. Remove the .251
pool entry after the public LoadBalancer service is gone if doing a staged
rollback. Restore the previous private policy targeting as part of the revert.
No Foundry data volume is created or deleted by this checkpoint.

## References

- [UniFi port forwarding](https://help.ui.com/hc/en-us/articles/235723207-UniFi-Gateway-Port-Forwarding)
- [Envoy certificates](https://gateway.envoyproxy.io/docs/tasks/security/tls-cert-manager/)
- [cert-manager DNS-01](https://cert-manager.io/docs/configuration/acme/dns01/)
