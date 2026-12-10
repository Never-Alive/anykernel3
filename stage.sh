#!/bin/bash
# Stage 6.12 Image, dtb, dtbo.img, and stripped vendor_boot modules into AnyKernel3.
set -euo pipefail

export PATH="$HOME/toolchains/neutron-clang/bin:$HOME/essentials/neutron-clang/bin:$HOME/.local/bin:$PATH"

AK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K_OUT="${K_OUT:-$HOME/rebase/sm8350-6.12/out}"
OUT_V="${OUT_V:-$HOME/rebase/out-vendor}"
MOD_LIST="${MOD_LIST:-$AK_DIR/modules.list.msm.lahaina}"

IMAGE="$K_OUT/arch/arm64/boot/Image"
DTB="$K_OUT/arch/arm64/boot/dtb"
DTBO="$K_OUT/arch/arm64/boot/dtbo.img"
MODS_IN="$K_OUT/modules_out"

[ -f "$IMAGE" ] || { echo "Missing $IMAGE (build kernel first)" >&2; exit 1; }
[ -f "$DTB" ] || { echo "Missing $DTB (build kernel with dtb first)" >&2; exit 1; }
[ -f "$DTBO" ] || { echo "Missing $DTBO (build kernel with dtbo.img first)" >&2; exit 1; }
[ -d "$MODS_IN" ] || { echo "Missing $MODS_IN (run make O=out -j4 first)" >&2; exit 1; }

REL=$(cat "$K_OUT/include/config/kernel.release")
echo "Staging ACK 6.12 release: $REL"

# Only build the 5.4-ROM /init wrapper (logsaver) when explicitly requested
if [ "${WITH_LOGSAVER:-0}" = "1" ]; then
	aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -o "$AK_DIR/tools/logsaver" "$AK_DIR/logsaver.c"
	aarch64-linux-gnu-strip "$AK_DIR/tools/logsaver"
else
	rm -f "$AK_DIR/tools/logsaver"
fi

cp -f "$IMAGE" "$AK_DIR/Image"
cp -f "$DTB" "$AK_DIR/dtb"
cp -f "$DTBO" "$AK_DIR/dtbo.img"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

M="$TMP/lib/modules/$REL"
mkdir -p "$M"

# Collect stripped in-tree modules (skip kunit/test modules)
for f in "$MODS_IN"/*.ko; do
	[ -f "$f" ] || continue
	b=$(basename "$f")
	case "$b" in
		*kunit*|*_test.ko|*-test.ko|time_test.ko|input_test.ko|lib_test.ko|fat_test.ko|qcom_edac.ko|tz_log_dlkm.ko|hdmi_dlkm.ko)
			continue ;;
		*) cp "$f" "$M/$b" ;;
	esac
done

# Collect and strip out-of-tree vendor modules
if [ -d "$OUT_V" ]; then
	find "$OUT_V" -name "*.ko" | while read -r f; do
		b=$(basename "$f")
		case "$b" in
			tz_log_dlkm.ko) continue ;;
			*)
				cp "$f" "$M/$b"
				llvm-strip --strip-debug "$M/$b"
				;;
		esac
	done
fi

# Generate modules.load (qcom_ion_compat.ko first, then Lahaina core + peripherals)
{
	echo qcom_ion_compat.ko

	if [ -f "$MOD_LIST" ]; then
		grep -v '^[[:space:]]*#' "$MOD_LIST" | sed '/^[[:space:]]*$/d'
	fi

	for m in \
		hwkm qti-fixed-regulator refgen \
		gpucc-sm8350 camcc-sm8350 videocc-sm8350 \
		pinctrl-spmi-gpio pinctrl-spmi-mpp \
		qcom-vadc-common qcom-spmi-adc5 qcom-spmi-adc-tm5 qcom-spmi-temp-alarm \
		bcl_pmic5 bcl_soc qti_cpufreq_cdev qti_devfreq_cdev qti_userspace_cdev msm_lmh_dcvs ddr_cdev sdpm_clk \
		reboot-mode qcom-pon pm8941-pwrkey qcom-hv-haptics msm_show_resume_irq \
		bam_dma msm_gpi sps_drv \
		msm_geni_serial i2c-msm-geni spi-msm-geni spidev i2c-dev \
		phy-generic phy-msm-snps-hs phy-msm-ssusb-qmp dwc3-msm \
		f_fs_ipc_log usb_f_cdev usb_f_gsi usb_f_qdss extcon-usb-gpio \
		qcom_glink qcom_glink_smem qcom_glink_spss qcom_smd glink_pkt glink_probe \
		smp2p smp2p_sleepstate \
		rproc_qcom_common qcom_pil_info qcom_q6v5 qcom_q6v5_pas qcom_sysmon qcom_spss \
		qmi_helpers pdr_interface qcom_pdr_msg qcom_pd_mapper qti_qmi_cdev qti_qmi_sensor \
		snd-usb-audio-qmi \
		qrtr qrtr-smd qrtr-mhi \
		msm_sharedmem gsim ipam ipanetm rmnet_mem rmnet_ctl rmnet_core rmnet_offload rmnet_shs rmnet_perf \
		si_core_module qsee_ipc_irq_bridge \
		qseecom_dlkm smcinvoke_dlkm qce50_dlkm qcedev-mod_dlkm qcrypto-msm_dlkm qrng_dlkm smmu_proxy_dlkm \
		qti_pmic_glink qti-battery-charger ucsi_qti_glink altmode-glink \
		qcom-cpufreq-hw qcom_lpm bwmon memlat \
		governor_gpubw_mon governor_msm_adreno_tz \
		panel_event_notifier msm_kgsl msm_drm \
		xiaomi_touch focaltech_touch mi_thermal_interface \
		mem_buf mem_buf_dev frpc-adsprpc \
		msm_ext_display fsa4480_i2c \
		pinctrl_lpi_dlkm pinctrl_wcd_dlkm snd_event_dlkm apr_dlkm \
		q6_notifier_dlkm q6_pdr_dlkm adsp_loader_dlkm q6_dlkm native_dlkm \
		swr_dlkm swr_ctrl_dlkm bolero_cdc_dlkm va_macro_dlkm tx_macro_dlkm rx_macro_dlkm \
		wcd_core_dlkm wcd9xxx_dlkm mbhc_dlkm wcd938x_slave_dlkm wcd938x_dlkm \
		stub_dlkm hdmi_dlkm swr_haptics_dlkm cs35l41_dlkm platform_dlkm machine_dlkm \
		rfkill btpower \
		pcie-pdc pci-msm-drv mhi mhi_dev_uci \
		cfg80211 wlan_firmware_service cnss_plat_ipc_qmi_svc cnss_utils cnss_prealloc cnss_nl cnss2 qca_cld3_qca6490 \
		zsmalloc zram tipc tipc_diag \
		qcom_subsys_compat qcom_usb_role_compat msm-vidc synx-driver msm-cvp qcom-pm8008 qcom-pm8008-regulator leds-qti-flash camera fpc1020_tee nfc_i2c ir-spi; do
		echo "${m}.ko"
	done
} | awk '!seen[$0]++' | while read -r mod; do
	[ -f "$M/$mod" ] && echo "$mod"
done > "$M/modules.load"

depmod -b "$TMP" "$REL"

missing=0
while read -r mod; do
	if ! grep -q "^${mod}:" "$M/modules.dep"; then
		echo "WARNING: $mod missing from modules.dep" >&2
		missing=$((missing + 1))
	fi
done < "$M/modules.load"
[ "$missing" -eq 0 ] || { echo "ERROR: $missing modules missing from modules.dep" >&2; exit 1; }

rm -rf "$AK_DIR/vendor_modules"
mkdir -p "$AK_DIR/vendor_modules"
cp "$M"/*.ko "$M/modules.dep" "$M/modules.load" "$M/modules.alias" "$M/modules.softdep" "$AK_DIR/vendor_modules/"

echo "Staged $(ls "$AK_DIR/vendor_modules"/*.ko | wc -l) modules ($(wc -l < "$AK_DIR/vendor_modules/modules.load") in modules.load) into vendor_modules/"
ls -lh "$AK_DIR/Image" "$AK_DIR/dtb" "$AK_DIR/dtbo.img"
