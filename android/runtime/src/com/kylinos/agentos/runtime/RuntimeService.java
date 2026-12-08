/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos.runtime;

import android.app.Service;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Binder;
import android.os.IBinder;
import android.os.RemoteException;
import android.os.ServiceManager;
import android.os.ServiceSpecificException;
import android.os.SystemClock;

import com.kylinos.xkernelvm.IXKernelVmControl;
import com.kylinos.xkernelvm.VmState;
import com.kylinos.xkernelvm.VmStatus;

import org.json.JSONObject;

import java.io.IOException;
import java.util.Arrays;
import java.util.Objects;

/** A restricted Android facade for the product's one Agent OS Guest. */
public final class RuntimeService extends Service {
    private static final String VM_SERVICE = "com.kylinos.xkernelvm.IXKernelVmControl/default";
    private static final String PERMISSION = "com.kylinos.agentos.permission.CONTROL_RUNTIME";
    private static final String CLIENT = "com.kylinos.agentos";
    private static final long WEB_READY_TIMEOUT_MS = 120_000;
    private static final int ERROR_UNAVAILABLE = 1;
    private static final int ERROR_BUSY = 2;
    private static final int ERROR_INVALID_RELEASE = 3;

    private final GuestControl guest = new GuestControl();
    private final Object requests = new Object();
    private WebRelay relay;

    private final IAgentOsRuntime.Stub binder = new IAgentOsRuntime.Stub() {
        @Override
        public String getVmState() throws RemoteException {
            return callAsRuntime(RuntimeService.this::readVmState);
        }

        @Override
        public void requestStart() throws RemoteException {
            callAsRuntime(RuntimeService.this::startVm);
        }

        @Override
        public void requestStop() throws RemoteException {
            callAsRuntime(RuntimeService.this::stopVm);
        }

        @Override
        public String getWebEntry() throws RemoteException {
            return callAsRuntime(RuntimeService.this::readWebEntry);
        }

        @Override
        public void requestUpdate(String repository, String ref) throws RemoteException {
            callAsRuntime(() -> updateGuest(repository, ref));
        }

        @Override
        public String getUpdateStatus() throws RemoteException {
            return callAsRuntime(RuntimeService.this::readUpdateStatus);
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        relay = ((RuntimeApplication) getApplication()).relay();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return binder;
    }

    private interface RuntimeCall<T> {
        T run() throws RemoteException;
    }

    private <T> T callAsRuntime(RuntimeCall<T> action) throws RemoteException {
        enforceCallingPermission(PERMISSION, "Agent OS Runtime permission required");
        PackageManager packages = getPackageManager();
        String[] callers = packages.getPackagesForUid(Binder.getCallingUid());
        if (callers == null || !Arrays.asList(callers).contains(CLIENT)
                || packages.checkSignatures(getPackageName(), CLIENT)
                        != PackageManager.SIGNATURE_MATCH) {
            throw new SecurityException("Agent OS client required");
        }

        long caller = Binder.clearCallingIdentity();
        try {
            return action.run();
        } finally {
            Binder.restoreCallingIdentity(caller);
        }
    }

    static IXKernelVmControl controller() {
        return IXKernelVmControl.Stub.asInterface(ServiceManager.checkService(VM_SERVICE));
    }

    private static boolean supportsAgentOs(VmStatus status) {
        return status != null && !status.protectedVm && status.viaAvf
                && status.cpuCount == 2 && status.memoryMib == 2048;
    }

    static boolean running(VmStatus status) {
        return supportsAgentOs(status)
                && (status.state == VmState.READY || status.state == VmState.RUNNING_NOT_READY);
    }

    private static boolean sameInstance(VmStatus before, VmStatus after) {
        return running(after) && before.instance == after.instance
                && Objects.equals(before.sessionId, after.sessionId);
    }

    private String readVmState() throws RemoteException {
        IXKernelVmControl control = controller();
        VmStatus status = control == null ? null : control.getStatus();
        if (!supportsAgentOs(status)) {
            return "UNAVAILABLE";
        }
        return switch (status.state) {
            case VmState.STOPPED -> relay.listening()
                    ? "STOPPED" : "UNAVAILABLE";
            case VmState.STARTING -> "STARTING";
            case VmState.READY, VmState.RUNNING_NOT_READY -> readWebState(control, status);
            case VmState.STOPPING -> "STOPPING";
            case VmState.FAILED, VmState.RECLAIM_UNKNOWN -> "FAILED";
            default -> "UNAVAILABLE";
        };
    }

    private String readWebState(IXKernelVmControl control, VmStatus status) {
        if (relay.listening()) {
            try {
                String current = guest.getStatus(control, status.instance).optString("status");
                if ("READY".equals(current) || "FAILED".equals(current)) {
                    return current;
                }
            } catch (IOException transportDown) {
                // The Guest can briefly close the control transport while starting.
            }
        }
        return status.startedAtElapsedMs > 0
                && SystemClock.elapsedRealtime() - status.startedAtElapsedMs >= WEB_READY_TIMEOUT_MS
                ? "FAILED" : "STARTING";
    }

    static IXKernelVmControl requireAgentOsController() throws RemoteException {
        IXKernelVmControl control = controller();
        if (control == null || !supportsAgentOs(control.getStatus())) {
            throw new ServiceSpecificException(ERROR_UNAVAILABLE, "Agent OS VM is not configured");
        }
        return control;
    }

    private Void startVm() throws RemoteException {
        synchronized (requests) {
            if (!relay.listening()) {
                throw new ServiceSpecificException(ERROR_UNAVAILABLE,
                        "Android loopback endpoint is unavailable");
            }
            requireAgentOsController().requestStart();
        }
        return null;
    }

    private Void stopVm() throws RemoteException {
        synchronized (requests) {
            requireAgentOsController().requestStop();
        }
        return null;
    }

    private String readWebEntry() throws RemoteException {
        IXKernelVmControl control = controller();
        VmStatus status = control == null ? null : control.getStatus();
        if (!relay.listening() || !running(status)) {
            return "";
        }
        try {
            String entry = guest.getWebEntry(control, status.instance);
            return sameInstance(status, control.getStatus()) ? entry : "";
        } catch (IOException unavailable) {
            return "";
        }
    }

    private Void updateGuest(String repository, String ref) throws RemoteException {
        if (!GuestControl.validRelease(repository, ref)) {
            throw new ServiceSpecificException(ERROR_INVALID_RELEASE,
                    "Enter a GitHub repository URL and a release tag");
        }
        synchronized (requests) {
            IXKernelVmControl control = requireAgentOsController();
            VmStatus status = control.getStatus();
            if (!running(status)) {
                throw new ServiceSpecificException(ERROR_UNAVAILABLE, "Guest is not running");
            }
            try {
                JSONObject reply = guest.requestUpdate(control, status.instance, repository, ref);
                String error = reply.optString("error");
                if ("BUSY".equals(error)) {
                    throw new ServiceSpecificException(ERROR_BUSY, "Another update is in progress");
                }
                if (!error.isEmpty() || "UNAVAILABLE".equals(guest.getUpdateStatus(reply))) {
                    throw new ServiceSpecificException(ERROR_INVALID_RELEASE,
                            "Guest rejected the update request");
                }
            } catch (IOException unavailable) {
                throw new ServiceSpecificException(ERROR_UNAVAILABLE,
                        "Guest update service is unavailable");
            }
        }
        return null;
    }

    private String readUpdateStatus() throws RemoteException {
        IXKernelVmControl control = controller();
        VmStatus status = control == null ? null : control.getStatus();
        if (!running(status)) {
            return "UNAVAILABLE";
        }
        try {
            return guest.getUpdateStatus(guest.getStatus(control, status.instance));
        } catch (IOException unavailable) {
            return "UNAVAILABLE";
        }
    }
}
