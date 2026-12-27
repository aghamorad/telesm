# Helper, device, and build ownership

## Root Cause
The previous helper slept/polled and retained merged unbounded output; a failed exit could be parsed as a successful inventory, and a non-USB type could be selected. Opening triggered synchronous work, multiple action/refresh states competed, and stale completion could overwrite a later window state. The old build deleted a prior app and ignored signing failure.

## Detection
Use the offline tests in Tests/TelesmProcessFixtures (local synthetic executable), Tests/UIFixture (zero-network fake inventory and never-shown native hosted view), and Tests/check_package.py (disposable output, exact extracted signature and identity). Reproduce on invented data only. Compare matched ten no-op fixtures and oversize output errors plus UI submission latency. No real helper or phone.

## Prevention
Separate, bound and drain streams; exit must succeed and structured data must be complete, not inferred from diagnostic text. Timeout/cancellation must reap the owned direct child, not unrelated processes; inherited write handles have bounded closure grace. Scope work to one visible owner, require unambiguous selection and preserve truthful acknowledgement status. Qualify actual hardware/physical UI and full runtime as separate gates. Stage exact committed input and verify native signature before exclusive publication. Do not start a real phone session or deploy this candidate during QA.
