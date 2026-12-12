import { Component, type PropsWithChildren } from 'react';
import { ActivityIndicator, StyleSheet, Text } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { colors } from '../theme/colors';

export function StorageNotice({ loading = false }: { loading?: boolean }) {
  return (
    <SafeAreaView style={styles.page}>
      {loading && <ActivityIndicator color={colors.accent} />}
      <Text accessibilityLiveRegion="polite" style={styles.notice}>
        {loading ? 'جاري فتح قاعدة البيانات…' : 'تعذّر فتح قاعدة البيانات. أغلق التطبيق وافتحه من جديد.'}
      </Text>
    </SafeAreaView>
  );
}

export class StorageBoundary extends Component<PropsWithChildren, { failed: boolean }> {
  state = { failed: false };

  static getDerivedStateFromError() {
    return { failed: true };
  }

  render() {
    return this.state.failed ? <StorageNotice /> : this.props.children;
  }
}

const styles = StyleSheet.create({
  page: { flex: 1, gap: 12, alignItems: 'center', justifyContent: 'center', padding: 24, backgroundColor: colors.background },
  notice: { color: colors.text, fontSize: 17, textAlign: 'center', writingDirection: 'rtl' },
});
