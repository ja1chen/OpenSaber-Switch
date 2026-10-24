extends "res://switch_adapter/bounded_import_transport.gd"
## Production entry point, not executed by offline or loopback test profiles.
## The UI must obtain the user's deliberate enable action and selected local
## RFC1918 IPv4 address. No discovery, auto-start, wildcard or loopback fallback.

func start_explicit(selected_local_ipv4: String, port: int = 45800) -> Dictionary:
	if selected_local_ipv4 == "127.0.0.1" or not Session._valid_authority(selected_local_ipv4 + ":" + str(port)):
		return {"ok": false, "code": "authority", "error": "Choose one explicit canonical private IPv4 address; wildcard, public, loopback and DNS addresses are not accepted."}
	return _start_bound_session(TCPServer.new(), selected_local_ipv4, port)
