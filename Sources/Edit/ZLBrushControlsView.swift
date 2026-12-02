import UIKit

final class ZLBrushControlsView: UIView {
    static let height: CGFloat = 44
    private static let sampleSize = CGSize(width: 38, height: 32)
    private static let iconSize = CGSize(width: 20, height: 20)
    private static let widthIcon = UIGraphicsImageRenderer.zl.renderImage(size: iconSize) { context in
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineCap(.round)
        for (index, width) in [CGFloat(1.25), 2.25, 3.25].enumerated() {
            let y = CGFloat(5 + index * 5)
            context.setLineWidth(width)
            context.move(to: CGPoint(x: 4, y: y))
            context.addLine(to: CGPoint(x: 16, y: y))
            context.strokePath()
        }
    }.withRenderingMode(.alwaysTemplate)

    private static let transparencyIcon = UIGraphicsImageRenderer.zl.renderImage(size: iconSize) { context in
        let circle = CGRect(x: 3, y: 3, width: 14, height: 14)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(1.4)
        context.strokeEllipse(in: circle)

        let grid = circle.insetBy(dx: 1.25, dy: 1.25)
        let cellSize = grid.width / 4
        context.addEllipse(in: grid)
        context.clip()
        context.setFillColor(UIColor.white.cgColor)
        for row in 0..<4 {
            for column in stride(from: row % 2, to: 4, by: 2) {
                context.fill(CGRect(
                    x: grid.minX + CGFloat(column) * cellSize,
                    y: grid.minY + CGFloat(row) * cellSize,
                    width: cellSize,
                    height: cellSize
                ))
            }
        }
    }.withRenderingMode(.alwaysTemplate)

    let widthSlider = UISlider()
    let transparencySlider = UISlider()

    private let widthButton = UIButton(type: .custom)
    private let transparencyButton = UIButton(type: .custom)
    private let sampleOutline = CALayer()
    private let sampleBackdrop = CALayer()
    private let sampleShade = CALayer()
    private let sampleColor = CALayer()
    private var sampleWidth: CGFloat = 6
    private var announcedTransparency: Float?

    init() {
        super.init(frame: .zero)

        backgroundColor = UIColor.black.withAlphaComponent(0.78)
        layer.cornerRadius = Self.height / 2
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        isAccessibilityElement = false

        configureModeButton(widthButton, image: Self.widthIcon, label: .brushWidth)
        configureModeButton(transparencyButton, image: Self.transparencyIcon, label: .brushTransparency)
        let modeControl = UIStackView(arrangedSubviews: [widthButton, transparencyButton])
        modeControl.distribution = .fillEqually
        modeControl.layer.cornerRadius = layer.cornerRadius
        modeControl.clipsToBounds = true

        configureSlider(widthSlider, label: .brushWidth)
        configureSlider(transparencySlider, label: .brushTransparency)
        widthSlider.minimumValue = 1
        widthSlider.maximumValue = 24
        transparencySlider.minimumValue = 0
        transparencySlider.maximumValue = 0.95

        let sliderContainer = UIView()
        for slider in [widthSlider, transparencySlider] {
            slider.translatesAutoresizingMaskIntoConstraints = false
            sliderContainer.addSubview(slider)
            NSLayoutConstraint.activate([
                slider.leadingAnchor.constraint(equalTo: sliderContainer.leadingAnchor),
                slider.trailingAnchor.constraint(equalTo: sliderContainer.trailingAnchor),
                slider.topAnchor.constraint(equalTo: sliderContainer.topAnchor),
                slider.bottomAnchor.constraint(equalTo: sliderContainer.bottomAnchor)
            ])
        }

        let sample = makeSampleView()
        let stack = UIStackView(arrangedSubviews: [modeControl, sliderContainer, sample])
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            modeControl.heightAnchor.constraint(equalTo: stack.heightAnchor),
            modeControl.widthAnchor.constraint(equalToConstant: Self.height * 2),
            sliderContainer.heightAnchor.constraint(equalTo: stack.heightAnchor),
            sample.widthAnchor.constraint(equalToConstant: Self.sampleSize.width),
            sample.heightAnchor.constraint(equalToConstant: Self.sampleSize.height)
        ])
        changeMode(widthButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(width: CGFloat, transparency: Float, strokeColor: UIColor) {
        if width.isFinite, width > 0 {
            let sliderWidth = Float(min(max(width, CGFloat(widthSlider.minimumValue)), CGFloat(widthSlider.maximumValue)))
            if widthSlider.value != sliderWidth {
                widthSlider.value = sliderWidth
            }
            sampleWidth = min(width, CGFloat(widthSlider.maximumValue))
        }
        if transparencySlider.value != transparency {
            transparencySlider.value = transparency
        }
        if announcedTransparency != transparency {
            transparencySlider.accessibilityValue = NumberFormatter.localizedString(
                from: NSNumber(value: transparency),
                number: .percent
            )
            announcedTransparency = transparency
        }

        updateSample(color: strokeColor.cgColor)
    }

    @objc private func changeMode(_ button: UIButton) {
        let isAdjustingWidth = button === widthButton
        widthButton.isSelected = isAdjustingWidth
        transparencyButton.isSelected = !isAdjustingWidth
        for modeButton in [widthButton, transparencyButton] {
            modeButton.tintColor = modeButton.isSelected ? .white : UIColor.white.withAlphaComponent(0.5)
            modeButton.accessibilityTraits = modeButton.isSelected ? [.button, .selected] : .button
        }
        widthSlider.isHidden = !isAdjustingWidth
        transparencySlider.isHidden = isAdjustingWidth
    }

    private func updateSample(color: CGColor) {
        // The shared sample is ready before the hidden toolbar is first laid out.
        let strokeFrame = CGRect(
            x: 3,
            y: (Self.sampleSize.height - sampleWidth) / 2,
            width: Self.sampleSize.width - 6,
            height: sampleWidth
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sampleOutline.frame = strokeFrame.insetBy(dx: -1, dy: -1)
        sampleOutline.cornerRadius = sampleWidth / 2 + 1
        sampleBackdrop.frame = strokeFrame
        sampleBackdrop.cornerRadius = sampleWidth / 2
        sampleShade.frame = CGRect(x: 0, y: 0, width: strokeFrame.width / 2, height: sampleWidth)
        sampleColor.frame = sampleBackdrop.bounds
        sampleColor.backgroundColor = color
        CATransaction.commit()
    }

    private func configureModeButton(_ button: UIButton, image: UIImage, label: ZLLocalLanguageKey) {
        button.setImage(image, for: .normal)
        button.accessibilityLabel = localLanguageTextValue(label)
        button.addTarget(self, action: #selector(changeMode(_:)), for: .touchUpInside)
    }

    private func configureSlider(_ slider: UISlider, label: ZLLocalLanguageKey) {
        slider.tintColor = .white
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.35)
        slider.accessibilityLabel = localLanguageTextValue(label)
    }

    private func makeSampleView() -> UIView {
        let sample = UIView()
        sample.isUserInteractionEnabled = false
        sampleOutline.backgroundColor = UIColor.white.withAlphaComponent(0.55).cgColor
        sampleBackdrop.masksToBounds = true
        sampleBackdrop.backgroundColor = UIColor(white: 0.78, alpha: 1).cgColor
        sampleShade.backgroundColor = UIColor(white: 0.27, alpha: 1).cgColor
        sampleBackdrop.addSublayer(sampleShade)
        sampleBackdrop.addSublayer(sampleColor)
        sample.layer.addSublayer(sampleOutline)
        sample.layer.addSublayer(sampleBackdrop)
        return sample
    }
}
