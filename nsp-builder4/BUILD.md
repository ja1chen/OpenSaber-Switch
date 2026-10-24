# Build
Requires existing official devkitPro devkitA64/libnx and Python3; no automatic download. Set DEVKITPRO to its installed path.

python3 builder/build.py host
python3 builder/build.py nx

Host executable only accepts fixed built-in PUBLIC test bytes. It cannot consume real key files. The NX executable has no key-file reader or network/installer code.

For NRO packaging, create an embedded directory containing payload/ with the five files from inputs/. Use official nacptool to create builder.nacp with name Open Saber NSP Builder4, author Open Saber + dot, version 0.3.5-builder4. Run elf2nro on builder/build-nx/saber-nsp-builder.elf with --nacp, --icon=inputs/control/icon_AmericanEnglish.dat and --romfsdir pointing to that embedded directory.

Game inputs are frozen and include the native NSO engine plus game.pck, not an NRO forwarder. Native input verification references the independently archived source ELF; the prepared inputs have exact hashes in evidence/PAYLOAD.json.

Only source/include/library from the bundled crypto dependency are supplied; unrelated example programs, test keys, networking/TLS applications and scripts are omitted.

Full native-input revalidation additionally needs the frozen game source ELF (SHA a8751a364ada8161f65654da8354f45f4e6788759a3242dbe67baad6a762b694); set SABER_SOURCE_ELF to its path. It is not duplicated in this small builder source archive. The previously retained native-build archive contains it. The complete public-vector NSP parser can also be called independently as validate(path), without a key file. The shipped builder compiles without that game ELF because its exact NSO input is included.

File-sharing regression retained from Builder2: python3 tools/test_exclusive_writer.py (requires a host build). The old NPDM object reproduces error30 under the explicit exclusive-writer host model; the fixed code must finish and validate the complete public-vector package. This is not a console filesystem proof.

Builder3 gates: build.py validates NPDM semantics before compilation, then checks five input hashes and the compiled manifest header. Run tools/test_npdm_validator.py (34 cases) and tools/test_build_gate.py (exact old input rejected by real entrypoint). tools/run_public_regressions.py parses the packed NPDM and verifies Program NCA signature2. tools/verify_embedded_builder.py checks the final NRO payload and NPDM. These are selected-profile/source/public-vector checks, not device boot proof. The old INPUT_BASELINE032.json is historical and contains the original erroneous unmasked handle count; it is not a current semantic pass.

Builder4: tools/test_romfs_padding.py checks old strict rejection, old poisoned forward gaps (864 bytes), fixed zero gaps, odd-size files and empty directories. tools/test_guard_extents.py checks read-only seek, existing-file overwrite, forward-hole rejection, overflow and slot reuse. Poison behavior is host-only and deliberately disables the production no-hole guard to reproduce the old bug; it is not compiled into the Switch executable. All real writes must be contiguous or overwrite already initialized bytes. User-generated NSPs and unknown residual content are never included in this source archive.
