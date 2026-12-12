import { ScrollView, StyleSheet, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { colors } from '../theme/colors';

export function HomeScreen() {
  return (
    <SafeAreaView style={styles.page}>
      <ScrollView contentContainerStyle={styles.content}>
        <Text accessibilityRole="header" style={styles.title}>حسابات الكهربائي</Text>
        <Text style={styles.subtitle}>النسخة الأولية للتطبيق</Text>
        <View style={styles.card}>
          <Text accessibilityRole="header" style={styles.cardTitle}>التخزين المحلي جاهز</Text>
          <Text style={styles.body}>التطبيق يعمل بدون إنترنت ويحفظ بياناته على هذا الجهاز.</Text>
          <Text style={styles.note}>شاشات الحسابات لم تُضف بعد.</Text>
        </View>
      </ScrollView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  page: { flex: 1, backgroundColor: colors.background },
  content: { paddingHorizontal: 24, paddingTop: 32, paddingBottom: 24, width: '100%', maxWidth: 540, alignSelf: 'center' },
  title: { color: colors.text, fontSize: 32, fontWeight: '700', textAlign: 'right', writingDirection: 'rtl' },
  subtitle: { color: colors.muted, fontSize: 17, marginTop: 6, textAlign: 'right', writingDirection: 'rtl' },
  card: { backgroundColor: colors.surface, borderColor: colors.border, borderWidth: 1, borderRadius: 20, marginTop: 28, padding: 20 },
  cardTitle: { color: colors.accent, fontSize: 21, fontWeight: '700', textAlign: 'right', writingDirection: 'rtl' },
  body: { color: colors.text, fontSize: 17, lineHeight: 29, marginTop: 8, textAlign: 'right', writingDirection: 'rtl' },
  note: { color: colors.muted, fontSize: 15, lineHeight: 25, marginTop: 10, textAlign: 'right', writingDirection: 'rtl' },
});
