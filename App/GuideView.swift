import SwiftUI

struct GuideView: View {
    @State private var selectedID: String = GuideLibrary.all.first?.id ?? "wifi-ethernet"

    private var selected: GuideDocument {
        GuideLibrary.all.first(where: { $0.id == selectedID }) ?? GuideLibrary.all[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("场景指南")
                        .font(.title2.bold())
                    Text("两套可直接照做的配置流程，与连接日志和规则检查配合使用。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("指南", selection: $selectedID) {
                    ForEach(GuideLibrary.all) { document in
                        Text(document.title).tag(document.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360)
            }
            .padding(18)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(selected.title)
                        .font(.title.bold())
                    Text(selected.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(selected.sections) { section in
                        GuideSectionView(section: section)
                    }
                }
                .padding(20)
                .frame(maxWidth: 940, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct GuideSectionView: View {
    let section: GuideSection

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let warning = section.warning {
                InfoBanner(icon: "exclamationmark.shield.fill", message: warning, color: .orange)
            }

            Text(section.title)
                .font(.headline)

            ForEach(section.paragraphs.indices, id: \.self) { index in
                Text(section.paragraphs[index])
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !section.steps.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(section.steps.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1).")
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .trailing)
                            Text(section.steps[index])
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !section.commands.isEmpty {
                CodeBlock(lines: section.commands)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
