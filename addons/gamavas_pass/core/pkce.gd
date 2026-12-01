extends RefCounted
## PKCE (RFC 7636) and the random values a sign-in needs.


static func base64_url(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes).replace("+", "-").replace("/", "_").replace("=", "")


static func from_base64_url(text: String) -> PackedByteArray:
	var s := text.replace("-", "+").replace("_", "/")
	while s.length() % 4 != 0:
		s += "="
	return Marshalls.base64_to_raw(s)


## 32 random bytes, url-safe: verifiers, state and nonces.
static func random_token() -> String:
	return base64_url(Crypto.new().generate_random_bytes(32))


## The S256 challenge for a verifier.
static func challenge(verifier: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(verifier.to_utf8_buffer())
	return base64_url(ctx.finish())
