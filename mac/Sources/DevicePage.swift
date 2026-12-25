import SwiftUI

/// Everything about this Mac: what "About This Mac" shows, plus live readings.
extension Dashboard {
    var devicePage: some View {
        let hardware = model.hardware
        return VStack(spacing: 14) {
            Group_ {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: hardware.model.contains("Book") ? "laptopcomputer" : "desktopcomputer")
                        .font(.system(size: 34, weight: .light)).foregroundStyle(.secondary).frame(width: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hardware.name).font(.system(size: 22, weight: .semibold)).lineLimit(1)
                        Text(hardware.summary).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(hardware.system).font(.system(size: 12, weight: .medium))
                        Text("Up \(uptime(since: hardware.booted))").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(14)
            }

            VStack(spacing: 6) {
                SectionTitle(hardware.efficiencyCores.isEmpty ? "Processor, \(hardware.cores.count) cores"
                             : "Processor, \(hardware.cores.count) cores")
                Group_ {
                    VStack(alignment: .leading, spacing: 12) {
                        if !hardware.performanceCores.isEmpty {
                            coreGroup(hardware.efficiencyCores.isEmpty ? "Cores" : "Performance cores", hardware.performanceCores)
                        }
                        if !hardware.efficiencyCores.isEmpty { coreGroup("Efficiency cores", hardware.efficiencyCores) }
                    }
                    .padding(12)
                    Divided()
                    InfoRow(label: "Chip", value: hardware.chip)
                    Divided()
                    InfoRow(label: "Total load", value: String(format: "%.0f%%, of which %.0f%% system", model.cpu, model.systemCPU))
                    Divided()
                    InfoRow(label: "Load average (1, 5, 15 min)", value: model.loadAverages)
                    Divided()
                    InfoRow(label: "Temperature state", value: model.thermal)
                }
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 6) {
                    SectionTitle("Memory")
                    Group_ {
                        InfoRow(label: "Installed", value: gigabytes(Memory.total))
                        Divided()
                        InfoRow(label: "Type", value: hardware.memoryType)
                        Divided()
                        InfoRow(label: "App", value: gigabytes(model.memory.app))
                        Divided()
                        InfoRow(label: "Wired", value: gigabytes(model.memory.wired))
                        Divided()
                        InfoRow(label: "Compressed", value: gigabytes(model.memory.compressed))
                        Divided()
                        InfoRow(label: "Cached files", value: gigabytes(model.memory.cached))
                        Divided()
                        InfoRow(label: "Swap used", value: gigabytes(model.swap))
                        Divided()
                        InfoRow(label: "Pressure", value: memoryPressure())
                    }
                }
                VStack(spacing: 6) {
                    SectionTitle("Graphics")
                    Group_ {
                        InfoRow(label: "GPU", value: model.gpu.name)
                        Divided()
                        InfoRow(label: "GPU cores", value: hardware.gpuCores > 0 ? "\(hardware.gpuCores)" : "—")
                        Divided()
                        InfoRow(label: "Load", value: String(format: "%.0f%%", model.gpu.device))
                        Divided()
                        InfoRow(label: "Memory in use", value: gigabytes(model.gpu.memory))
                        Divided()
                        InfoRow(label: "Support", value: hardware.metal)
                        ForEach(model.displays) { display in
                            Divided()
                            InfoRow(label: display.name, value: display.detail)
                        }
                    }
                }
            }

            VStack(spacing: 6) {
                SectionTitle("Storage")
                Group_ {
                    ForEach(Array(model.volumes.enumerated()), id: \.element.id) { index, volume in
                        if index > 0 { Divided() }
                        VStack(spacing: 6) {
                            HStack {
                                Text(volume.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(volume.format).font(.system(size: 11)).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(fileSize(volume.free)) free of \(fileSize(volume.total))")
                                    .font(.system(size: 12)).monospacedDigit()
                            }
                            SegmentBar(parts: [(1 - volume.free / volume.total, .level(1 - volume.free / volume.total))])
                        }
                        .padding(12)
                    }
                }
            }

            if let battery = model.battery {
                VStack(spacing: 6) {
                    SectionTitle("Battery")
                    Group_ {
                        InfoRow(label: "Charge", value: "\(battery.charge)%")
                        Divided()
                        InfoRow(label: "Power", value: battery.charging ? "Charging" : battery.pluggedIn ? "Plugged in" : "On battery")
                        Divided()
                        InfoRow(label: "Health", value: battery.health > 0 ? "\(battery.health)%" : "—")
                        Divided()
                        InfoRow(label: "Charge cycles", value: "\(battery.cycles)")
                    }
                }
            }

            VStack(spacing: 6) {
                SectionTitle("Identity")
                Group_ {
                    InfoRow(label: "Computer name", value: hardware.name, copy: hardware.name)
                    Divided()
                    InfoRow(label: "Model", value: hardware.model)
                    Divided()
                    InfoRow(label: "Model identifier", value: hardware.identifier, copy: hardware.identifier)
                    Divided()
                    InfoRow(label: "Model number", value: hardware.modelNumber)
                    Divided()
                    HStack(spacing: 8) {
                        Text("Serial number").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Text(showSerial.value ? hardware.serial : "Hidden").font(.system(size: 12)).textSelection(.enabled)
                        Button(showSerial.value ? "Hide" : "Show") { showSerial.value.toggle() }.buttonStyle(.push)
                    }
                    .padding(.horizontal, 12).frame(height: 30)
                    Divided()
                    InfoRow(label: "System", value: hardware.system)
                    Divided()
                    InfoRow(label: "Kernel", value: hardware.kernel)
                }
            }
        }
    }

    private func coreGroup(_ title: String, _ cores: [Hardware.Core]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(cores.count) \(title.lowercased())").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(cores, id: \.id) { core in
                    let load = model.coreLoads.indices.contains(core.id) ? model.coreLoads[core.id] : 0
                    VStack(spacing: 3) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08))
                            RoundedRectangle(cornerRadius: 3).fill(Color.level(load / 100)).frame(height: max(2, 44 * load / 100))
                        }
                        .frame(height: 44)
                        Text(String(format: "%.0f", load)).font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: 44)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
