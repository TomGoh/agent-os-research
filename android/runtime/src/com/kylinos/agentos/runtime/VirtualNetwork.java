/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.annotation.SuppressLint;
import android.content.Context;
import android.net.LinkAddress;
import android.net.TetheringInterface;
import android.net.TetheringManager;
import android.net.TetheringManager.TetheringRequest;
import android.os.RemoteException;
import android.os.SystemClock;

import com.kylinos.xkernelvm.IXKernelVmControl;
import com.kylinos.xkernelvm.VmState;
import com.kylinos.xkernelvm.VmStatus;

import java.util.Set;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/** Owns this product's named Virtual tethering request, never the global type. */
final class VirtualNetwork {
    private static final String TAP = "xkdsh0";
    private static final String V10_TAP = "avf_tap_fixed";
    private static final long TETHER_TIMEOUT_MS = 15_000;
    private static final long START_CONFIRM_TIMEOUT_MS = 5_000;

    private enum Phase { IDLE, STARTING, ACTIVE, STOPPING, RELEASING, FAILED }

    private final ScheduledExecutorService worker = Executors.newSingleThreadScheduledExecutor();
    private final TetheringManager manager;
    private final TetheringRequest request;
    private volatile Phase phase = Phase.IDLE;
    private volatile boolean tethered;
    private volatile boolean v10Tethered;

    // Only the worker mutates the request state and processes the asynchronous callbacks.
    private boolean accepted;
    private boolean watching;
    private boolean failure;
    private long deadline;
    private long sequence;

    VirtualNetwork(Context context) {
        manager = context.getSystemService(TetheringManager.class);
        request = buildRequest();
        if (manager != null) {
            worker.execute(() -> manager.registerTetheringEventCallback(worker,
                    new TetheringManager.TetheringEventCallback() {
                        @Override
                        public void onTetheredInterfacesChanged(Set<TetheringInterface> interfaces) {
                            tetherChanged(interfaces);
                        }
                    }));
        }
    }

    // TetheringService checks TETHER_PRIVILEGED for requests with an interface name. Avoid
    // assigning the general NETWORK_SETTINGS permission solely for the builder annotation.
    @SuppressLint("MissingPermission")
    private static TetheringRequest buildRequest() {
        return new TetheringRequest.Builder(TetheringManager.TETHERING_VIRTUAL)
                .setInterfaceName(TAP)
                .setConnectivityScope(TetheringManager.CONNECTIVITY_SCOPE_GLOBAL)
                .setStaticIpv4Addresses(new LinkAddress("10.0.2.2/24"),
                        new LinkAddress("10.0.2.15/24"))
                .build();
    }

    boolean available() {
        return manager != null;
    }

    boolean ready() {
        return tethered && phase == Phase.ACTIVE;
    }

    boolean busyWithV10() {
        return v10Tethered;
    }

    String transitionalState() {
        return switch (phase) {
            case STARTING -> "STARTING";
            case STOPPING, RELEASING -> "STOPPING";
            case FAILED -> "FAILED";
            default -> "";
        };
    }

    void requestStart() {
        worker.execute(() -> {
            if (phase == Phase.STARTING || phase == Phase.ACTIVE
                    || phase == Phase.STOPPING || phase == Phase.RELEASING) {
                return;
            }
            if (!available() || v10Tethered) {
                phase = Phase.FAILED;
                return;
            }

            phase = Phase.STARTING;
            accepted = false;
            deadline = SystemClock.elapsedRealtime() + TETHER_TIMEOUT_MS;
            long operation = ++sequence;
            try {
                manager.startTethering(request, worker, new TetheringManager.StartTetheringCallback() {
                    @Override
                    public void onTetheringStarted() {
                        if (sequence == operation && phase == Phase.STARTING) {
                            accepted = true;
                            maybeStartVm();
                        }
                    }

                    @Override
                    public void onTetheringFailed(int error) {
                        if (sequence == operation && phase == Phase.STARTING) {
                            release(true);
                        }
                    }
                });
            } catch (IllegalArgumentException | SecurityException failure) {
                phase = Phase.FAILED;
            }
            watch();
        });
    }

    void requestStop() {
        worker.execute(() -> {
            if (phase == Phase.STOPPING || phase == Phase.RELEASING) {
                return;
            }
            ++sequence;
            phase = Phase.STOPPING;
            try {
                IXKernelVmControl control = RuntimeService.controller();
                if (control == null) {
                    phase = Phase.FAILED;
                    return;
                }
                control.requestStop();
            } catch (RemoteException | RuntimeException stopFailed) {
                phase = Phase.FAILED;
                return;
            }
            watch();
        });
    }

    private void tetherChanged(Set<TetheringInterface> interfaces) {
        tethered = interfaces.stream().anyMatch(iface -> TAP.equals(iface.getInterface()));
        v10Tethered = interfaces.stream().anyMatch(iface -> V10_TAP.equals(iface.getInterface()));
        if (phase == Phase.STARTING) {
            maybeStartVm();
        } else if (phase == Phase.IDLE && tethered) {
            // A persistent process can restart while its system-owned lease remains active.
            phase = Phase.ACTIVE;
            watch();
        } else if (phase == Phase.RELEASING && !tethered) {
            phase = failure ? Phase.FAILED : Phase.IDLE;
        }
    }

    private void maybeStartVm() {
        if (!accepted || !tethered) {
            return;
        }
        try {
            RuntimeService.requireAgentOsController().requestStart();
            phase = Phase.ACTIVE;
            deadline = SystemClock.elapsedRealtime() + START_CONFIRM_TIMEOUT_MS;
        } catch (RemoteException | RuntimeException startFailed) {
            release(true);
        }
    }

    private void watch() {
        if (!watching) {
            watching = true;
            worker.schedule(this::poll, 1, TimeUnit.SECONDS);
        }
    }

    private void poll() {
        watching = false;
        if (phase == Phase.IDLE || phase == Phase.FAILED) {
            return;
        }
        long now = SystemClock.elapsedRealtime();
        if (phase == Phase.STARTING) {
            if (now >= deadline) {
                release(true);
            }
        } else if (phase == Phase.RELEASING) {
            if (now >= deadline) {
                phase = tethered || failure ? Phase.FAILED : Phase.IDLE;
            }
        } else {
            VmStatus status = vmStatus();
            if (status != null && status.reclaimConfirmed
                    && (status.state == VmState.STOPPED || status.state == VmState.FAILED
                            || status.state == VmState.UNAVAILABLE)
                    && (phase == Phase.STOPPING || now >= deadline)) {
                release(phase == Phase.ACTIVE && status.state != VmState.STOPPED);
            }
        }
        if (phase != Phase.IDLE && phase != Phase.FAILED) {
            watch();
        }
    }

    private static VmStatus vmStatus() {
        try {
            IXKernelVmControl control = RuntimeService.controller();
            return control == null ? null : control.getStatus();
        } catch (RemoteException unavailable) {
            return null;
        }
    }

    private void release(boolean failed) {
        if (!available()) {
            phase = failed ? Phase.FAILED : Phase.IDLE;
            return;
        }
        failure = failed;
        phase = Phase.RELEASING;
        deadline = SystemClock.elapsedRealtime() + TETHER_TIMEOUT_MS;
        long operation = ++sequence;
        try {
            manager.stopTethering(request, worker, new TetheringManager.StopTetheringCallback() {
                @Override
                public void onStopTetheringSucceeded() {
                    if (sequence == operation && phase == Phase.RELEASING && !tethered) {
                        phase = failure ? Phase.FAILED : Phase.IDLE;
                    }
                }

                @Override
                public void onStopTetheringFailed(int error) {
                    if (sequence == operation && phase == Phase.RELEASING) {
                        phase = tethered || failure ? Phase.FAILED : Phase.IDLE;
                    }
                }
            });
        } catch (IllegalArgumentException | SecurityException stopFailed) {
            phase = Phase.FAILED;
        }
        watch();
    }
}
