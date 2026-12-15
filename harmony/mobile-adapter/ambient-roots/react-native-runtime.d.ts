/* oxlint-disable typescript/no-explicit-any, typescript/consistent-type-definitions */
declare module 'react-native' {
  import type { Component, ComponentType, ReactNode } from 'react'
  export const View: ComponentType<ViewProps>
  export const Text: ComponentType<TextProps>
  export const Pressable: ComponentType<PressableProps>
  export const ScrollView: ComponentType<ScrollViewProps>
  export class FlatList<ItemT = any> extends Component<FlatListProps<ItemT>> {
    scrollToIndex(params: { index: number; animated?: boolean; viewPosition?: number }): void
    scrollToOffset(params: { offset: number; animated?: boolean }): void
    scrollToEnd(params?: { animated?: boolean }): void
  }
  export const SectionList: ComponentType<Record<string, any>>
  export const Image: ComponentType<{
    source?: ImageSourcePropType
    style?: StyleProp<ImageStyle>
    resizeMode?: string
    onLoad?: (event: NativeSyntheticEvent<{ source: { width: number; height: number } }>) => void
    onError?: (event: NativeSyntheticEvent<any>) => void
    accessible?: boolean
    accessibilityLabel?: string
    [key: string]: any
  }> & {
    getSize: (
      uri: string,
      success: (width: number, height: number) => void,
      failure?: (error: any) => void
    ) => void
  }
  export const ActivityIndicator: ComponentType<Record<string, any>>
  export const Modal: ComponentType<Record<string, any>>
  export const Switch: ComponentType<Record<string, any>>
  export const RefreshControl: ComponentType<Record<string, any>>
  export const KeyboardAvoidingView: ComponentType<Record<string, any>>
  export const TouchableOpacity: ComponentType<Record<string, any>>
  export class TextInput extends Component<TextInputProps & Record<string, any>> {
    focus(): void
    blur(): void
    clear(): void
    isFocused(): boolean
    setNativeProps(props: Record<string, any>): void
    setSelection(start: number, end: number): void
  }
  export type TextInputInstance = TextInput
  export type ScrollView = ScrollViewInstance

  export type AppStateStatus = 'active' | 'background' | 'inactive' | 'unknown' | 'extension'

  export const Platform: {
    OS: 'ios' | 'android' | 'web' | 'windows' | 'macos'
    Version: string | number
    constants?: Record<string, any>
    select: <T>(specifics: { [platform: string]: T | undefined; default?: T }) => T
  }
  export const AppState: {
    currentState: AppStateStatus
    addEventListener: (
      type: string,
      listener: (nextAppState: AppStateStatus) => void
    ) => { remove(): void }
  }
  export const BackHandler: {
    addEventListener: (eventName: string, handler: () => boolean) => { remove(): void }
  }
  export const AccessibilityInfo: {
    isScreenReaderEnabled: () => Promise<boolean>
    isReduceMotionEnabled: () => Promise<boolean>
    addEventListener: (eventName: string, handler: (enabled: boolean) => void) => { remove(): void }
    announceForAccessibility: (announcement: string) => void
    announceForAccessibilityWithOptions: (
      announcement: string,
      options?: Record<string, any>
    ) => void
  }
  export const Keyboard: {
    addListener: (
      eventName: string,
      callback: (event: {
        endCoordinates: { height: number; screenY: number }
        duration: number
        easing?: string
      }) => void
    ) => { remove(): void }
    dismiss: () => void
    metrics: () => { height: number; screenY: number } | undefined
  }
  export const Dimensions: {
    get: (dim: 'window' | 'screen') => { width: number; height: number; scale: number }
    addEventListener: (
      type: 'change',
      handler: (dims: {
        window: { width: number; height: number; scale: number }
        screen: { width: number; height: number; scale: number }
      }) => void
    ) => { remove(): void }
  }
  export function useWindowDimensions(): {
    width: number
    height: number
    scale: number
    fontScale: number
  }
  export const Linking: {
    openURL: (url: string) => Promise<void>
    canOpenURL: (url: string) => Promise<boolean>
  }
  export const Share: {
    share: (content: { message?: string; url?: string; title?: string }) => Promise<{
      action: string
    }>
  }
  export const Alert: {
    alert: (title: string, message?: string, buttons?: any[], options?: any) => void
  }
  export const StyleSheet: {
    create: <T extends Record<string, any>>(styles: T) => T
    hairlineWidth: number
    absoluteFill: ViewStyle
    absoluteFillObject: ViewStyle
    flatten: <T>(style?: StyleProp<T>) => T
  }
  export const Easing: {
    linear: (t: number) => number
    ease: (t: number) => number
    quad: (t: number) => number
    cubic: (t: number) => number
    bezier: (x1: number, y1: number, x2: number, y2: number) => (t: number) => number
    in: (easing: (t: number) => number) => (t: number) => number
    out: (easing: (t: number) => number) => (t: number) => number
    inOut: (easing: (t: number) => number) => (t: number) => number
  }
  export namespace Animated {
    export class Value {
      constructor(value: number)
      interpolate(config: any): AnimatedInterpolation<number>
      setValue(value: number): void
      stopAnimation(callback?: (value: number) => void): void
    }
    export class ValueXY {
      constructor(value?: { x: number; y: number })
    }
    export type AnimatedInterpolation<T = number | string> = any
    export type CompositeAnimation = {
      start: (cb?: (result: { finished: boolean }) => void) => void
      stop: () => void
    }
    export const View: ComponentType<ViewProps>
    export const Text: ComponentType<TextProps>
    export const ScrollView: ComponentType<ScrollViewProps>
    export function timing(value: any, config: any): CompositeAnimation
    export function spring(value: any, config: any): CompositeAnimation
    export function parallel(animations: any[]): CompositeAnimation
    export function sequence(animations: any[]): CompositeAnimation
    export function loop(animation: any): CompositeAnimation
    export function delay(time: number): CompositeAnimation
    export function event(...args: any[]): any
    export function createAnimatedComponent<T>(component: T): T
  }
  export const NativeModules: Record<string, Record<string, any>>
  export function findNodeHandle(componentOrHandle: any): number | null
  export const PixelRatio: {
    get(): number
    getFontScale(): number
    roundToNearestPixel(layoutSize: number): number
  }
}
