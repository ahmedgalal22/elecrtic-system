import { NavigationContainer, DefaultTheme } from '@react-navigation/native';
import { createNativeStackNavigator } from '@react-navigation/native-stack';
import { StatusBar } from 'expo-status-bar';
import { SQLiteProvider } from 'expo-sqlite';
import { Suspense } from 'react';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { StorageBoundary, StorageNotice } from './src/components/StorageNotice';
import { initializeDatabase } from './src/db/initializeDatabase';
import { HomeScreen } from './src/screens/HomeScreen';
import { colors } from './src/theme/colors';

type RootStack = { Home: undefined };
const Stack = createNativeStackNavigator<RootStack>();
const navigationTheme = {
  ...DefaultTheme,
  colors: { ...DefaultTheme.colors, background: colors.background, text: colors.text },
};

export default function App() {
  return (
    <SafeAreaProvider>
      <StatusBar style="dark" />
      <StorageBoundary>
        <Suspense fallback={<StorageNotice loading />}>
          <SQLiteProvider databaseName="electrician.db" onInit={initializeDatabase} useSuspense>
            <NavigationContainer direction="rtl" theme={navigationTheme}>
              <Stack.Navigator screenOptions={{ headerShown: false }}>
                <Stack.Screen name="Home" component={HomeScreen} />
              </Stack.Navigator>
            </NavigationContainer>
          </SQLiteProvider>
        </Suspense>
      </StorageBoundary>
    </SafeAreaProvider>
  );
}
