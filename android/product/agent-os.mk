# Include from a Kylin100 product with the in-kernel XHyper host driver.
agent_os_product_path := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

ifndef AGENT_OS_VM_SERVICE_DIR
$(error AGENT_OS_VM_SERVICE_DIR must point to the patched x-kernel VM service source tree)
endif
ifndef AGENT_OS_PAYLOAD_DIR
$(error AGENT_OS_PAYLOAD_DIR must point to the generated kernel.bin, dummy.img and rootfs.img)
endif

PRODUCT_PACKAGES += \
    AgentOs \
    AgentOsRuntime \
    agent_os_bridge \
    agent_os_vm_config \
    xkernel_vm_service \
    XKernelVmControl

PRODUCT_PACKAGES_DEBUG += xkernel_vmctl

SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += \
    $(agent_os_product_path)/sepolicy/private \
    $(agent_os_product_path)/../network/sepolicy \
    $(AGENT_OS_VM_SERVICE_DIR)/sepolicy/private

# The product build generates these files from the versioned inputs in Agent OS.
PRODUCT_COPY_FILES += \
    $(foreach f,kernel.bin dummy.img rootfs.img,$(AGENT_OS_PAYLOAD_DIR)/$(f):$(TARGET_COPY_OUT_SYSTEM_EXT)/etc/agent_os/$(f))
