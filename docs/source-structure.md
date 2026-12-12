# Source structure observations

Format 1; source revision `83979eba67097cd2e94c0b7206264dc7933fe541`.

1060 production source files; 1154 test source files containing `@Test`; 230 unclassified; 45 excluded.

Physical lines include comments and blank lines. Counts are advisory, not limits.

## Largest production files

| Path | SwiftPM target | Lines |
| --- | --- | ---: |
| `Sources/SwiftTUIRuntime/Lifecycle/AnimationController.swift` | SwiftTUIRuntime | 5496 |
| `Sources/SwiftTUIViews/Modifiers/StyleModifiers.swift` | SwiftTUIViews | 1699 |
| `Sources/SwiftTUICore/Raster/Rasterizer+Paint.swift` | SwiftTUICore | 1614 |
| `Sources/SwiftTUIGraph/Registries/ScrollPositionRegistry.swift` | SwiftTUIGraph | 1483 |
| `Sources/SwiftTUICore/Styling/ResolvedCollectionStyleLayout.swift` | SwiftTUICore | 1304 |
| `Sources/SwiftTUIRuntime/Host/ImageBlendCompositor.swift` | SwiftTUIRuntime | 1290 |
| `Sources/SwiftTUITestSupport/RealTerminalJourneySupport.swift` | SwiftTUITestSupport | 1169 |
| `Sources/SwiftTUIViews/State/DynamicPropertyUpdatePass.swift` | SwiftTUIViews | 1135 |
| `Sources/SwiftTUIViews/Environment/ResolveContext.swift` | SwiftTUIViews | 1131 |
| `Sources/SwiftTUICore/Measure/CollectionVisibleLayout.swift` | SwiftTUICore | 1128 |
| `Sources/SwiftTUIRuntime/DefaultRenderer.swift` | SwiftTUIRuntime | 1100 |
| `Sources/SwiftTUIRuntime/Lifecycle/AnimationTransitionBodyRemoval.swift` | SwiftTUIRuntime | 1099 |
| `Sources/SwiftTUICore/Raster/Rasterizer+PaintCommands.swift` | SwiftTUICore | 1089 |
| `Sources/SwiftTUIViews/TabViews/TabViewStyles.swift` | SwiftTUIViews | 1070 |
| `Sources/SwiftTUIRuntime/Rendering/DefaultRendererFrameHeadCoordinator.swift` | SwiftTUIRuntime | 1040 |
| `Sources/SwiftTUIRuntime/RunLoop/RunLoop+Rendering.swift` | SwiftTUIRuntime | 1040 |
| `Sources/SwiftTUIGraph/Resolve/NodeHandlers.swift` | SwiftTUIGraph | 995 |
| `Sources/SwiftTUICore/Measure/LayoutEngine+MeasurementWorkStack.swift` | SwiftTUICore | 992 |
| `Sources/SwiftTUIRuntime/Terminal/POSIXTerminalHost.swift` | SwiftTUIRuntime | 984 |
| `Sources/SwiftTUIViews/Layout/CustomLayoutErasure.swift` | SwiftTUIViews | 984 |
| `Sources/SwiftTUIViews/State/State.swift` | SwiftTUIViews | 977 |
| `Sources/SwiftTUICore/Draw/DrawExtractor.swift` | SwiftTUICore | 970 |
| `Sources/SwiftTUICore/Semantics/Semantics.swift` | SwiftTUICore | 947 |
| `Sources/SwiftTUIViews/NavigationViews/NavigationStack.swift` | SwiftTUIViews | 943 |
| `Sources/SwiftTUIRuntime/Input/TerminalInputParser.swift` | SwiftTUIRuntime | 925 |
| `Sources/SwiftTUIGraph/Resolve/ViewNode.swift` | SwiftTUIGraph | 905 |
| `Sources/SwiftTUIViews/Presentation/ToastPresentation.swift` | SwiftTUIViews | 897 |
| `Sources/SwiftTUIRuntime/HostWire/HostWireFrameEncoder.swift` | SwiftTUIRuntime | 880 |
| `Platforms/Android/Sources/SwiftTUIAndroidHost/AndroidHostSceneHost.swift` | SwiftTUIAndroidHost | 872 |
| `Sources/SwiftTUIViews/TabViews/BuiltinTabViewStyles.swift` | SwiftTUIViews | 869 |

## Suite ownership

| Category | Files |
| --- | ---: |
| consumer-fixture-integration | 3 |
| consumer-import | 2 |
| core-rendering | 117 |
| graph | 71 |
| integration | 4 |
| runtime-integration | 529 |
| source-policy | 8 |
| target-contract | 75 |
| test-support | 9 |
| unclassified | 230 |
| view-authoring | 106 |

## Unclassified test sources

- `Platforms/Android/Tests/SwiftTUIAndroidHostTests/AdversarialSetAAndroidABIBoundaryTests.swift` (SwiftTUIAndroidHostTests)
- `Platforms/Android/Tests/SwiftTUIAndroidHostTests/AdversarialSetBAndroidHostTests.swift` (SwiftTUIAndroidHostTests)
- `Platforms/Android/Tests/SwiftTUIAndroidHostTests/AndroidAccessibilityActionTests.swift` (SwiftTUIAndroidHostTests)
- `Platforms/Android/Tests/SwiftTUIAndroidHostTests/AndroidHostABIInfoTests.swift` (SwiftTUIAndroidHostTests)
- `Platforms/Android/Tests/SwiftTUIAndroidHostTests/AndroidHostLinkOpeningTests.swift` (SwiftTUIAndroidHostTests)
- `Platforms/Android/Tests/SwiftTUIAndroidHostTests/AndroidTextInputTests.swift` (SwiftTUIAndroidHostTests)
- `Tests/SwiftTUIAnimatedImageTests/AdversarialSetAAnimatedCodecTests.swift` (SwiftTUIAnimatedImageTests)
- `Platforms/CLI/Tests/SwiftTUICLITests/AdversarialSetBCLITests.swift` (SwiftTUICLITests)
- `Platforms/CLI/Tests/SwiftTUICLITests/NativeAccessibilityPreferencesTests.swift` (SwiftTUICLITests)
- `Platforms/CLI/Tests/SwiftTUICLITests/POSIXReadinessSourceTests.swift` (SwiftTUICLITests)
- `Platforms/CLI/Tests/SwiftTUICLITests/TerminalRunnerRoutingTests.swift` (SwiftTUICLITests)
- `Platforms/CLI/Tests/SwiftTUICLITests/WindowsCompanionDiscoveryTests.swift` (SwiftTUICLITests)
- `Tests/SwiftTUICoreTests/AccessibilityExtractionScalingTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/AccessibilityTextInputLayoutTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/AdversarialSetAContentTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/AdversarialSetALayoutCompositionTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/AdversarialSetAMeasurementTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/AdversarialSetAPathTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/AdversarialSetARenderTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/CellEffectRasterTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/LayoutMetadataValueEqualityTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/MeasurementReentryStackHeadroomTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/ModalFocusLifetimeTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/Pointer/PointerCallbackDepartureTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/RasterCellStorageTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/RasterHalfCellCompositionTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUICoreTests/TextRasterClippingTests.swift` (SwiftTUICoreTests)
- `Tests/SwiftTUIGraphTests/FocusArrivalLifetimeTests.swift` (SwiftTUIGraphTests)
- `Tests/SwiftTUIGraphTests/TypedReuseValueTests.swift` (SwiftTUIGraphTests)
- `Tests/SwiftTUIGraphTests/ViewGraphDirtyLedgerTests.swift` (SwiftTUIGraphTests)
- `Tests/SwiftTUIGraphTests/ViewNodeIDAllocationTests.swift` (SwiftTUIGraphTests)
- `Tests/SwiftTUIGraphTests/ViewNodeParentCycleTests.swift` (SwiftTUIGraphTests)
- `Platforms/Embedding/Tests/SwiftTUIPTYPrimitivesTests/AdversarialSetATerminalProcessBoundaryTests.swift` (SwiftTUIPTYPrimitivesTests)
- `Platforms/Embedding/Tests/SwiftTUIPTYPrimitivesTests/PTYAllocationTests.swift` (SwiftTUIPTYPrimitivesTests)
- `Tests/SwiftTUITests/AccessibilityColorPolicyTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AccessibilityCompositionContractTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AccessibilityFocusStateTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AccessibilityLargeTextWireBudgetTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AccessibilityRepresentationAnimationReuseTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AccessibilityTransparencyTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AccessibilityWireBudgetTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAAnimationRuntimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetACanvasCompositionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetACollectionBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAColorPaintBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetACommandCompositionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAControlBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetACustomLayoutTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAEditorRuntimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAFocusOwnershipTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAFrameBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAGestureCompositionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAHostPolicyTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAHotReloadBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAIdentityCurrencyTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAImageBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAInputTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAInteractionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAPathStrokeBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAPreferenceLifecycleTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAPresentationCompositionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAProfilingBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetARasterTranslationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAReaderReviewTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAReaderTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetARuntimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetASceneBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAScrollLayoutBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetASemanticsTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAStateTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAStyleBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetATerminalInputLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetATerminalInteractionDepthTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetATerminalOutputLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetATerminalOutputTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetATerminalPOSIXLifecycleTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetATextFigureBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetAWireTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBAccessibilityStructureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBAccessibilityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBCanvasTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBCollectionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBColorTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBCommandTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBConfigurationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBContainerTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBDataFlowTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBDiagnosticsTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBEncodingTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBEnvironmentTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBExitTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBFocusTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBGestureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBHotReloadTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBIdentityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBImageTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBInputParserTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBJPEGTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBLayoutTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBNavigationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBPresentationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBRasterTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBSceneTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBScrollTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBScrollViewTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBShapeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBTerminalOutputTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBTerminalTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBTextFigureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBTextInputTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBTextLayoutTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetBTransitionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCCaptureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCControlLayoutTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCDiagnosticTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCFocusGestureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCGradientTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCIngressTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCObserverTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCRemovalTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCScopedServicesTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCScrollCollectionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetCScrollGeometryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDBatchedControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDContainerTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDDisabledControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDElisionControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDMemoControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDModalControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDResizeControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDVirtualControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetDWideControlTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEActiveRouteLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEControlLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEFocusLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEItemLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEModifierLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEPresentationLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetEReaderLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetESessionLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetETaskLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetETerminalLifetimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetGAnimationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetGCodecTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetGColorTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetGGeometryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetGParserTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AdversarialSetGTextTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/AnimatableArraySiteTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/BodyRootConditionalTransitionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/BrowserEditingAccessibilityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CellLayerOccupantJourneyTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CellStatePlacementTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CollectionAccessibilityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CollectionAccessibilityTransportRegressionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CollectionMeasurementBenchmarkTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CollectionScrollBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ColorBoundaryContractsTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/CompositeAccessibilityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/DeclaredStateOwnershipTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/DisclosureGroupContentAccessibilityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/DisclosureGroupContentLayoutTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/DuplicateAccessibilityStructureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/DuplicateDefaultFocusTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ExitTestChildSpawnTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/FirstFrameFocusAdoptionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/FocusRequestConsumptionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/HostEnvironmentTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/HostGeometryRuntimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/IdentifiedTransitionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/IndexedDuplicateEntityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/InjectedInputOwnershipTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/KeyboardActivationCharacterizationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/KeyboardFocusParityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/LazyStackViewportCacheTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/LinkOpeningTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ListRealizationCharacterizationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ListRowBehaviourCharacterizationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ModalDefaultFocusTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/NavigationDestinationDeclarationIdentityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ObservableAnimationTransactionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/OffscreenAccessibilityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/OutputEncodingBoundaryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/PreparedCaptureIsolationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/PreparedImageRepaintTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ProfilingEncodingContractTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/RealizedRowAnimationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/RendererRootIdentityTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/RetainedCellPreparationSiteTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ScrollGeometryElisionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ScrollRevealAfterResizeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ShapeInsetCompositionTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/SpacerMinimumAllocationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/SpinnerListLifecycleRuntimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/StateMutationDuringViewUpdateTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TableRealizationCharacterizationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalBorrowedOutputTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalCellEncodingTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalHostBackpressureTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalInputEnvelopeChunkingTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalOutputContractTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalParserRecoveryTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TerminalReaderTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TextFieldViewportTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TextInputCompositionRuntimeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TextInputContrastTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/TextParagraphTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ToolbarStripItemSetChangeTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/UnboundedRealizationCharacterizationTests.swift` (SwiftTUITests)
- `Tests/SwiftTUITests/ValueLabelContrastTests.swift` (SwiftTUITests)
- `Tests/SwiftTUIViewsTests/AdversarialSetAAnimationValueTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/AdversarialSetAEditingTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/AdversarialSetBAnimationTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/AdversarialSetBNumericTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/BindingOwnershipContractTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/GeometryReaderOwnerTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/GestureOwnershipAndHandoffTests.swift` (SwiftTUIViewsTests)
- `Tests/SwiftTUIViewsTests/TextInputCompositionTests.swift` (SwiftTUIViewsTests)
- `Platforms/WASI/Tests/WASIHostWireBridgeTests/AccessibilityActionWireTests.swift` (SwiftTUIWASIHostWireBridgeTests)
- `Platforms/WASI/Tests/WASIHostWireBridgeTests/AdversarialSetAWASIRecordBoundaryTests.swift` (SwiftTUIWASIHostWireBridgeTests)
- `Platforms/WASI/Tests/WASIHostWireBridgeTests/AdversarialSetBWASIBridgeTests.swift` (SwiftTUIWASIHostWireBridgeTests)
- `Platforms/WASI/Tests/WASIHostWireBridgeTests/HostWireIncrementalInputTests.swift` (SwiftTUIWASIHostWireBridgeTests)
- `Platforms/WASI/Tests/WASIHostWireBridgeTests/HostWireTransportEnvironmentTests.swift` (SwiftTUIWASIHostWireBridgeTests)
- `Platforms/WebHost/Tests/SwiftTUIWebHostTests/AdversarialSetAWebProtocolBoundaryTests.swift` (SwiftTUIWebHostTests)
- `Platforms/WebHost/Tests/SwiftTUIWebHostTests/AdversarialSetBWebHostTests.swift` (SwiftTUIWebHostTests)
- `Platforms/WebHost/Tests/SwiftTUIWebHostTests/WebHostCompanionTests.swift` (SwiftTUIWebHostTests)
- `Platforms/WebHost/Tests/SwiftTUIWebHostTests/WebHostIngressTests.swift` (SwiftTUIWebHostTests)
- `Platforms/WebHost/Tests/SwiftTUIWebHostTests/WebHostProtocolValidationTests.swift` (SwiftTUIWebHostTests)
- `Platforms/WebHost/Tests/SwiftTUIWebHostTests/WebSocketHostEnvironmentTests.swift` (SwiftTUIWebHostTests)
