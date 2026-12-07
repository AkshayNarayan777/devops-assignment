# Dynamic domain mapping

## The short version

In Kubernetes, **a domain is just an Ingress object**. The ingress controller
(Traefik) *watches* the API for Ingress objects and updates its routing table
the moment one is created, changed or deleted. cert-manager *watches* the same
objects and issues a TLS certificate for every host it sees.

So mapping a new domain is: **create one small Ingress → routing live in
seconds → certificate issued automatically.** Nothing is redeployed or
restarted, and no other tenant is touched.

## What happens step by step

```
scripts/add-domain.sh user1 shop.user1.example.com
   │
   ├─ 1. validate the domain name
   ├─ 2. check no OTHER tenant already owns this domain   (anti-hijack)
   ├─ 3. kubectl apply  Ingress "domain-shop-user1-example-com" in namespace user1
   │        host: shop.user1.example.com  ->  Service user1
   │        annotation: cert-manager.io/cluster-issuer: platform-ca
   │
   ├─ Traefik sees the new Ingress  ->  new route active (~1-2 s)
   ├─ cert-manager sees the annotation -> Certificate -> signed -> Secret (~5 s)
   │
   └─ 4. curl https://shop.user1.example.com  (TLS verified)  ✔
```

Removing a domain deletes that one Ingress (and its certificate Secret).

## Two kinds of domains

| | Platform subdomain | Custom domain |
|---|---|---|
| Example | `user1.example.com` | `shop.user1.example.com`, `www.customer.com` |
| Where it is defined | `tenants/user1.yaml` → `ingress.hosts` (in Git, deployed by CI) | Created at runtime by `add-domain.sh` (in production: by the platform API when a user adds a domain in the UI) |
| Needs a deploy? | Changing the list is a normal Git change | **No** |

## Safety rules built in

- **No domain hijacking:** a domain already used by another tenant's Ingress
  is refused.
- **Quota:** each tenant can have at most 10 Ingress objects
  (`count/ingresses.networking.k8s.io` in the tenant ResourceQuota).
- **Isolation:** the custom-domain Ingress lives in the tenant's own
  namespace and can only point to that tenant's Service.

## Local vs production

Locally, the domains resolve through `/etc/hosts` (or `curl --resolve`) and
certificates come from a local CA, because we don't own `example.com`.

In production, the same mechanism would be used with these real-world pieces:

1. **Wildcard DNS** `*.example.com → load balancer IP`. Every platform
   subdomain works immediately, with no DNS change per tenant.
2. **Wildcard certificate** for `*.example.com` from Let's Encrypt (DNS-01
   challenge), or one certificate per host.
3. **Customer domains:** the customer adds a `CNAME www.customer.com →
   sites.example.com`, then proves ownership with a TXT record. After
   verification, the platform creates the Ingress, and cert-manager gets a
   Let's Encrypt certificate through the HTTP-01 challenge.
4. **ExternalDNS** to manage DNS records for domains we control.
5. At large scale (thousands of domains): Traefik/Caddy "on-demand TLS" or a
   CDN in front, so certificates are issued on the first request.
